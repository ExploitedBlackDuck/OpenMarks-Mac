// Compiled only into an isolated WebKit profile target.
import Cocoa
import WebKit

@MainActor
func profileTransfers(web: WKWebView, store: Library) async {
  let folder = Bundle.main.bundleURL.deletingLastPathComponent()
  let input = folder.appendingPathComponent("fixture.json")
  let log = folder.appendingPathComponent("results.txt")
  // Separate high-water marks. WebKit manages additional processes outside the
  // application and its direct children. Never add these values together.
  let start = Date()
  var lines = [String]()
  func record(_ step: String) {
    var own = rusage()
    var helper = rusage()
    getrusage(RUSAGE_SELF, &own)
    getrusage(RUSAGE_CHILDREN, &helper)
    lines.append(
      String(
        format: "%.2fs  app %.1f MiB  child %.1f MiB  %@",
        Date().timeIntervalSince(start), Double(own.ru_maxrss) / 1_048_576,
        Double(helper.ru_maxrss) / 1_048_576, step))
    try? (lines.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)
  }
  func script(_ source: String, _ args: [String: Any] = [:]) async throws -> String {
    try await web.callAsyncJavaScript(source, arguments: args, in: nil, contentWorld: .page)
      as? String ?? ""
  }
  do {
    let empty = try await script(
      "await window.readyForTests; return ready && db.revision === 0 ? 'ready' : 'failed'")
    guard empty == "ready" else { throw Failure("Expected a new profile") }
    record("ready")
    let plan = try store.prepare(input, generation: false)
    record("previewed")
    let count = plan["count"] as! Int
    let result = try await script(
      """
      await change({ op:'restorePrepared', token });
      if (!ready || db.bookmarks.length!==count || found.length!==count) throw Error('Restore failed');
      return 'restored ' + found.length + ', note characters in list state ' +
        db.bookmarks.reduce((s,b)=>s+(b.notes?.length||0),0);
      """, ["token": plan["token"]!, "count": count])
    record(result)
    let search = try await script(
      """
      const large = db.bookmarks.length===2048;
      $('q').value=large ? 'notes title 2047' : 'guide';
      await $('q').oninput();
      if (found.length!==(large?1:2)) throw Error('Search failed');
      const item=found[0];
      await edit(item);
      if (large && !$('notes').value.startsWith('notes ')) throw Error('Notes missing');
      const len=$('notes').value.length;
      if (large && len < 64000) throw Error('Short notes');
      await $('cancel').onclick();
      return 'searched and opened ' + len + ' note characters';
      """)
    record(search)
    let edited = try await script(
      """
      const item=found[0];
      await change({op:'favorite',ids:[item.id]});
      if (db.bookmarks.find(x=>x.id===item.id).favorite===item.favorite) throw Error('Favorite failed');
      $('q').value='';
      await $('q').oninput();
      if (found.length!==count) throw Error('Lost rows');
      return 'PASS favorite and clear search';
      """, ["count": count])
    record(edited)
  } catch { record("ERROR " + String(describing: error)) }
  NSApp.stop(nil)
  NSApp.postEvent(
    NSEvent.otherEvent(
      with: .applicationDefined, location: .zero, modifierFlags: [],
      timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
}
