#if RENDER
  import Cocoa
  import WebKit

  // Development fixture runner. Linked only into the separate review target.
  @MainActor
  func renderFixtures(web: WKWebView, window: NSWindow, store: Library) async {
    let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
      "visual-tests")
    var lines = [String]()
    func capture(_ name: String, width: Int, source: WKWebView? = nil) async throws {
      let config = WKSnapshotConfiguration()
      config.snapshotWidth = NSNumber(value: Double(width) / window.backingScaleFactor)
      let image = try await (source ?? web).takeSnapshot(configuration: config)
      guard let tiff = image.tiffRepresentation,
        let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
      else {
        throw Failure("Snapshot conversion failed")
      }
      try data.write(to: folder.appendingPathComponent(name + ".png"))
    }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let app = folder.deletingLastPathComponent().appendingPathComponent("OpenMarks.app")
      for (name, icon) in [
        ("built", NSWorkspace.shared.icon(forFile: app.path)),
        ("application", NSApp.applicationIconImage!),
      ] {
        let image = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
          icon.draw(in: rect)
          return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:])
        else { throw Failure("Couldn't render the " + name + " icon") }
        try png.write(to: folder.appendingPathComponent(name + "-icon.png"))
        let teal = (0..<bitmap.pixelsWide).filter { x in
          guard let color = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB)
          else { return false }
          return color.alphaComponent > 0.9 && color.greenComponent - color.redComponent > 0.15
        }
        guard teal.count >= bitmap.pixelsWide / 10 else {
          throw Failure("Missing bookmark artwork on " + name + " icon")
        }
        lines.append("PASS " + name + " icon renders its teal artwork")
      }
      _ = try await web.callAsyncJavaScript(
        """
        await window.readyForTests;
        if (!ready || db.revision !== 0 || $('demoIntro').hidden) throw Error('Missing demo entry');
        await $('openDemo').onclick();
        """, arguments: [:], in: nil, contentWorld: .page)
      guard let shell = NSApp.delegate as? Shell, let demoView = shell.demoWeb,
        let panel = shell.demoWindow else { throw Failure("No demo window.") }
      for _ in 0..<100 {
        if (try? await demoView.evaluateJavaScript("!!window.readyForTests")) as? Bool == true { break }
        try await Task.sleep(nanoseconds: 50_000_000)
      }
      _ = try await demoView.callAsyncJavaScript(
        """
        await window.readyForTests;
        if (!ready || !demoMode || $('demoBar').hidden || $('view').value !== 'grid'
            || db.bookmarks.length !== 100 || found[0].title !== 'Python Documentation'
            || getComputedStyle($('import')).display !== 'none') throw Error('Demo grid failed');
        for (const count of document.querySelectorAll('#nav small')) {
          if (!count.offsetHeight) continue;
          const range = document.createRange();
          range.selectNodeContents(count);
          if (range.getClientRects().length > 1) throw Error('Wrapped sidebar count');
        }
        """, arguments: [:], in: nil, contentWorld: .page)
      try await capture("demo-1240", width: 1240, source: demoView)
      _ = try await demoView.callAsyncJavaScript(
        """
        $('q').value = 'Python Documentation';
        draw();
        if (found[0]?.id !== 'sample-001' || found.length >= 100) throw Error('Demo search failed');
        await change({op:'favorite',ids:['sample-001']});
        if (db.revision !== 2 || !found[0].favorite) throw Error('Demo edit failed');
        await change({op:'trash',ids:['sample-001']});
        if (found.some(b => b.id === 'sample-001')) throw Error('Demo trash failed');
        await change({op:'restore',ids:['sample-001']});
        if (db.revision !== 4 || found[0]?.id !== 'sample-001') throw Error('Demo restore failed');
        """, arguments: [:], in: nil, contentWorld: .page)
      try shell.displayDemo()
      guard shell.demoWindow === panel else { throw Failure("Demo was opened twice.") }
      panel.close()
      guard shell.demoStore == nil, shell.demoWeb == nil,
        try object(store.run("identity"))["revision"] as? Int == 0
      else { throw Failure("Closing the demo affected the main library.") }
      lines.append("PASS isolated demo window, search, favorite, trash, restore and close")
      _ = try await web.callAsyncJavaScript(
        """
        await window.readyForTests;
        if (!ready || db.revision!==0) throw Error('Expected an empty test library');
        const items=sampleItems();
        items.at(-1).title='長いタイトル Résumé '.repeat(30);
        await change({op:'import',items});
        if (db.bookmarks.length!==12) throw Error('Fixture import failed');
        """, arguments: [:], in: nil, contentWorld: .page)
      let exchange = BrowserExchange(root: store.directory)
      let target =
        try object(exchange.receive(Data(#"{"op":"register"}"#.utf8)))["target"] as! String
      let trial = store.directory.appendingPathExtension("sync-fixture")
      try FileManager.default.createDirectory(at: trial, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: trial) }
      for width in [390, 1240] {
        window.setContentSize(NSSize(width: width, height: 800))
        let review = try await web.callAsyncJavaScript(
          """
          await $('workspace').onclick();
          if(!$('tools').open) throw Error('Library tools failed');
          await $('newProfile').onclick();
          $('profileName').value=(width===390?'Study links':'Reference shelf');
          const boxes=readButtons('scopePick');
          boxes.forEach(box=>box.click());
          const picks=readButtons('linkPick');
          if(picks.length<2) throw Error('Missing profile preview');
          picks[0].click();
          $('targetCode').value=target;
          $('targetCode').onchange();
          await $('persistProfile').onclick();
          if($('readerTags').checked||$('readerNotes').checked||$('readerPages').checked)throw Error('Reader options must be off initially');
          $('readerTags').checked=true;
          await $('saveReader').onclick();
          if(!toolStatus.textContent.includes('Saved and verified 11 links'))throw Error('Phone export '+toolStatus.textContent);
          await $('saveMobile').onclick();
          if(!toolStatus.textContent.includes('Saved and verified 11 editable links'))throw Error('Mobile export '+toolStatus.textContent);
          await $('sendBrowser').onclick();
          if(!toolStatus.textContent.includes('Review browser folder'))throw Error(toolStatus.textContent);
          if(!profiles.some(p=>p.name===(width===390?'Study links':'Reference shelf') && p.skip.length===1)) throw Error('Profile save '+toolStatus.textContent);
          await new Promise(resolve=>{requestAnimationFrame(()=>requestAnimationFrame(resolve));setTimeout(resolve,500)});
          return $('tools').scrollWidth<=$('tools').clientWidth+1;
          """, arguments: ["width": width, "target": target], in: nil, contentWorld: .page)
        guard review as? Bool == true else { throw Failure("Profiles overflow") }
        try await capture("tools-" + String(width), width: width)
        _ = try await web.callAsyncJavaScript(
          """
          await $('tool1').onclick();
          await $('checkpoint').onclick();
          if (!$('revision0')) throw Error('Missing history '+toolStatus.textContent);
          await $('revision0').onclick();
          if (!$('historyRows')) throw Error('Missing history rows '+toolStatus.textContent);
          for(const n of [2,3,4]) {
            await $('tool'+n).onclick();
            if(!toolBody.children.length||$('tools').scrollWidth>$('tools').clientWidth+1) throw Error('Tab '+n+' '+toolStatus.textContent);
          }
          await $('folderSync').onclick();
          if(!$('applySync'))throw Error('Sync comparison '+toolStatus.textContent);
          await $('applySync').onclick();
          if(!toolStatus.textContent.includes('Verified both copies'))throw Error('Sync save '+toolStatus.textContent);
          $('tools').close();
          await new Promise(resolve=>setTimeout(resolve,50));
          """, arguments: [:], in: nil, contentWorld: .page)
        lines.append(
          "PASS library tools, selected profile, checkpoint, history, inbox, sessions and sync at "
            + String(width))
      }
      for width in [390, 810, 1240, 1788] {
        for dark in [false, true] {
          let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
          window.appearance = appearance
          web.appearance = appearance
          window.setContentSize(NSSize(width: width, height: width == 390 ? 844 : 800))
          window.center()
          for layout in ["list", "grid"] {
            let name = "\(width)-\(dark ? "dark":"light")-\(layout)"
            let result = try await web.callAsyncJavaScript(
              """
              $('view').value=layout;
              draw();
              await new Promise(resolve=>{ requestAnimationFrame(()=>requestAnimationFrame(resolve)); setTimeout(resolve,500); });
              return [innerWidth,document.documentElement.scrollWidth,matchMedia('(prefers-color-scheme:dark)').matches,
                document.querySelectorAll('.row').length,document.querySelectorAll('[data-icon]:empty').length].join(' ');
              """, arguments: ["layout": layout], in: nil, contentWorld: .page)
            let values = (result as? String ?? "").split(separator: " ")
            guard values.count == 5, Int(values[0]) == width, let contentWidth = Int(values[1]),
              contentWidth <= width, values[2] == String(dark), values[3] == "12", values[4] == "0"
            else { throw Failure(name + " failed layout or icon checks") }
            lines.append(name + " " + values.joined(separator: " "))
            try await capture(name, width: width)
          }
        }
      }
      window.setContentSize(NSSize(width: 390, height: 844))
      window.center()
      let result = try await web.callAsyncJavaScript(
        """
        await new Promise(resolve=>{ requestAnimationFrame(()=>requestAnimationFrame(resolve)); setTimeout(resolve,500); });
        const assert=(truth,reason)=>{if(!truth)throw Error(reason)};
        assert(narrow(),'Narrow layout');
        drawer(true);
        assert(document.activeElement===$('closeSide') && $('main').inert, 'Drawer focus');
        drawer(false);
        assert(document.activeElement===$('sidebarToggle') && !$('main').inert,'Return focus');
        document.documentElement.style.fontSize='150%';
        edit(db.bookmarks.find(b=>b.id==='sample-11'));
        assert($('title').value.length>300 && document.activeElement===$('title'),'Long title');
        assert($('editor').scrollWidth <= $('editor').clientWidth+1,'Editor overflow');
        $('editor').close();
        await new Promise(resolve=>{ requestAnimationFrame(()=>requestAnimationFrame(resolve)); setTimeout(resolve,500); });
        assert(document.documentElement.scrollWidth<=innerWidth,'Large text overflow');
        document.documentElement.style.fontSize='';
        const item={...baseItem(),url:'https://example.org/?b=3&a=a%2Fb#note',title:'WebKit',notes:'Offline draft'};
        await change({op:'save',item});
        const saved=db.bookmarks.find(b=>b.title==='WebKit');
        assert(saved?.url===item.url,'Exact URL');
        await change({op:'save',item:{...item,id:saved.id,notes:'Edited offline'}});
        await change({op:'favorite',ids:[saved.id]});
        await change({op:'trash',ids:[saved.id]});
        await change({op:'restore',ids:[saved.id]});
        const loaded=await bridge({op:'load'});
        const final=loaded.state.bookmarks.find(b=>b.id===saved.id);
        assert(final.notes==='Edited offline' && final.favorite && !final.trashed,'Restart');
        const url='https://example.net/'+ 'abc'.repeat(80);
        const raw='<A title="1 > 0" href="'+url+'" tags="Books, Caf&eacute;">A &amp; B</A>';
        const html='<DL><DT>'+raw+'<DD>Some <i>notes</i><DT>'+raw+
          '<DT><A href="https://127.1">Bad</A><img src="https://example.invalid/unused"></DL>';
        preview(planImport([{name:'fixture.html',text:html}],db));
        assert($('details').textContent.includes(url) && !$('details').querySelector('img'),'Preview URL');
        assert($('preview').scrollWidth <= $('preview').clientWidth+1,'Preview overflow');
        assert($('details').scrollWidth <= $('details').clientWidth+1,'Long URL overflow');
        $('skipMatches').click();
        assert($('plan').textContent.includes('1 to add · 2 skipped'),'Match selection');
        await $('commitImport').onclick();
        assert($('toast').firstChild.textContent==='Imported 1 bookmark','Singular import');
        const marked=(await bridge({op:'load'})).state.bookmarks.filter(b=>b.url===url);
        assert(marked.length===1 && marked[0].description==='Some notes' &&
          marked[0].tags.join(',')==='Books,Café' && marked[0].sourceKey[1]===raw,'Browser import');
        const many=Array.from({length:2000},(_,i)=>({
          ...baseItem(), title:'Entry '+String(i).padStart(4,'0'), url:'https://example.net/'+i,
          collection:'Index', created:'2025-06-23', notes:'Find this entry '+i
        }));
        $('view').value='list';
        await change({op:'import',items:many});
        navigate('c:Index');
        assert(found.length===2000,'Large import');
        const redraw=()=>{
          draw(false);
          return $('list').offsetHeight;
        };
        redraw();
        const started=performance.now();
        for (let i=0;i<3;i++) assert(redraw()>0,'Result list layout');
        const elapsed=Math.round(performance.now()-started);
        const rendered=$('list').querySelectorAll('.row').length;
        const timing=found.length+' matches, '+rendered+' rendered, 3 WebKit redraws with layout in '+elapsed+' ms';
        assert(rendered===100,'Page size');
        const press=(node,key,shiftKey=false)=>node.dispatchEvent(
          new KeyboardEvent('keydown',{key,shiftKey,bubbles:true,cancelable:true}));
        const index=()=>document.activeElement.closest('.row')?.dataset.index;
        $('q').focus();
        press($('q'),'ArrowDown');
        assert(index()==='0','Focus first result');
        press(document.activeElement,'ArrowUp');
        assert(document.activeElement===$('q'),'Return to search');
        focusRow(found[99].id);
        press(document.activeElement,'ArrowDown');
        assert(index()==='100' && pageStart===100,'Forward across pages');
        press(document.activeElement,'ArrowUp');
        assert(index()==='99' && pageStart===0,'Back across pages');
        pageBars[1].lastElementChild.click();
        assert(index()==='100' && pageStart===100,'Next page action');
        $('select').click();
        $('allVisible').click();
        assert(picked.size===100,'Select current page only');
        $('q').value='Entry 0100';
        $('q').oninput();
        assert(picked.size===1 && found.length===1,'Hidden selections removed');
        $('select').click();
        $('q').value='';
        $('q').oninput();
        assert(document.documentElement.scrollWidth<=innerWidth,'Pager overflow');
        preview(planImport([{name:'again.html',text:raw}],db));
        press($('cancelImport'),'Tab',true);
        assert(document.activeElement===$('details'),'Preview reverse tab to list');
        press($('details'),'Tab',true);
        assert(document.activeElement===$('nextMatch'),'Reverse tab reaches match navigation');
        press($('nextMatch'),'Tab',true);
        assert(document.activeElement===$('skipMatches'),'Preview reverse tab');
        press($('skipMatches'),'Tab');
        assert(document.activeElement===$('nextMatch'),'Next match button reachable');
        $('nextMatch').click();
        assert(document.activeElement===$('nextMatch') && $('details').querySelector('[aria-current=true]'),'Match focus retained');
        press($('nextMatch'),'Tab');
        assert(document.activeElement===$('details'),'Scrollable preview reachable');
        $('skipMatches').click();
        $('skipMatches').focus();
        press($('skipMatches'),'Tab');
        assert(document.activeElement===$('details') && $('matchNav').hidden,'Hidden match button skipped');
        $('cancelImport').click();
        assert(performance.getEntriesByType('resource').every(e=>!/^https?:/.test(e.name)),'Unexpected remote resource');
        return timing+' | PASS page navigation, keyboard focus, scoped selection, drawer, focus, long title, 150% text, save, edit, favorite, trash, restore, reload, URL preview, duplicate selection, browser import and no remote resource entries';
        """, arguments: [:], in: nil, contentWorld: .page)
      lines.append(result as? String ?? "No test result")
      for width in [390, 1240] {
        let appearance = NSAppearance(named: width == 390 ? .darkAqua : .aqua)
        window.appearance = appearance
        web.appearance = appearance
        window.setContentSize(NSSize(width: width, height: width == 390 ? 844 : 800))
        window.center()
        let fits = try await web.callAsyncJavaScript(
          """
          $('toast').hidden=true;
          if (!selecting) $('select').click();
          picked.clear();
          pageStart=100;
          picked.add(found[100].id);
          picked.add(found[102].id);
          renderRows();
          window.scrollTo(0,0);
          await new Promise(resolve=>{requestAnimationFrame(()=>requestAnimationFrame(resolve));setTimeout(resolve,500)});
          return innerWidth===width && document.documentElement.scrollWidth<=width &&
            !$('bulk').hidden && picked.size===2 && document.querySelectorAll('.row').length===100 &&
            !pageBars[0].hidden && !pageBars[1].hidden && pageBars[0].getBoundingClientRect().bottom<innerHeight;
          """, arguments: ["width": width], in: nil, contentWorld: .page)
        guard fits as? Bool == true else { throw Failure("Page or selection controls overflow") }
        let name = width == 390 ? "390-dark-paging" : "1240-light-paging"
        try await capture(name, width: width)
        lines.append("PASS " + name + " with 2 selected on page 2")
      }
      _ = try exchange.receive(
        Data(
          #"{"op":"capture","session":true,"name":"Study group","links":[{"title":"One","url":"https://one.example/"},{"title":"Two","url":"https://two.example/"}]}"#
            .utf8))
      _ = try await web.callAsyncJavaScript(
        """
        await $('workspace').onclick();
        await $('tool2').onclick();
        $('batch0').onclick();
        readButtons('pickOne')[1].click();
        await $('addBatch').onclick();
        const captured=db.bookmarks.filter(b=>b.collection==='Sessions/Study group');
        if(captured.length!==1||captured[0].title!=='One') throw Error('Session capture '+toolStatus.textContent);
        await $('tool3').onclick();
        if(!$('session0'))throw Error('Missing session');
        $('session0').onclick();
        if(readButtons('pickOne').length!==1) throw Error('Session choices');
        $('tools').close();
        """, arguments: [:], in: nil, contentWorld: .page)
      lines.append("PASS WebKit selected session capture, browser target and native folder sync")
      _ = try await web.callAsyncJavaScript(
        """
        if(selecting)$('select').onclick();
        $('q').value='';navigate('all');
        const same='https://secure.example.net/research';
        const items=['A','B'].map((s,i)=>({...baseItem(),title:'Combine '+s,url:same,collection:'QA',tags:['source '+s],notes:'Entry '+s,created:'2025-11-04'}));
        await change({op:'import',items});
        function needs(value,label){if(!value)throw Error(label+' '+toolStatus.textContent+' '+$('toast').textContent);}
        const query='domain:example.net tag:"source a" after:2025-10-31 before:2025-11-05 text:entry';
        const pickedRows=()=>db.bookmarks.filter(b=>b.url===same&&!b.trashed);
        needs(pickedRows().length===2,'Import pair');
        const first=pickedRows()[0];
        await manage('attach',{id:first.id,name:'reading.txt',type:'text/x-openmarks-snapshot',hex:'536e617073686f744e6565646c65'});
        needs(db.bookmarks.filter(compileSearch('text:snapshotneedle has:snapshot',db)).length===1,'Index snapshot text');
        await $('savedMenu').onclick();
        $('queryInput').value=query;$('queryName').value='Shelf';
        await $('saveQuery').onclick();
        needs($('runQ0'),'Save search');
        $('runQ0').onclick();
        needs(found.length===1,'Run search');
        $('q').value='domain:secure.example.net';draw();
        const dt={setData:()=>{}};
        $('list').ondragstart({target:$('list').querySelector('.book'),dataTransfer:dt});
        const target=[...$('nav').querySelectorAll('button')].find(b=>b.dataset.scope==='c:Index');
        needs(target,'Collection target');
        await $('nav').ondrop({target,preventDefault(){}});
        needs(pickedRows().some(b=>b.collection==='Index'),'Move by drag event');
        $('select').onclick();$('allVisible').onclick();await $('editBatch').onclick();
        $('newFolder').value='QA/Joined';$('addTags').value='shared';$('newStatus').value='read';
        await $('applyBulk').onclick();
        needs(pickedRows().every(b=>b.collection==='QA/Joined'&&b.tags.includes('shared')&&b.status==='read'),'Bulk edit');
        await $('organize').onclick();await $('tool8').onclick();
        $('oldTag').value='shared';$('newTag').value='Both';await $('renameTag').onclick();
        needs(pickedRows().every(b=>b.tags.includes('Both')),'Rename tag');
        await $('tool7').onclick();
        const option=[...$('dupGroup').options].find(o=>o.textContent.includes(same));
        needs(option,'Duplicate group');
        $('dupGroup').value=option.value;$('dupGroup').onchange();
        await $('combine').onclick();
        needs(pickedRows().length===1&&pickedRows()[0].notes.includes('Entry A')&&pickedRows()[0].notes.includes('Entry B'),'Combine');
        await $('tool9').onclick();needs(readButtons('pickOne').length===1&&$('runChecks').disabled,'Opt in to check');
        $('tools').close();navigate('trash');$('select').onclick();$('allVisible').onclick();
        await $('editBatch').onclick();await $('applyBulk').onclick();
        needs($('tools').open&&$('approvePurge'),'Guard deletion');
        $('approvePurge').checked=true;await $('applyBulk').onclick();
        needs(db.bookmarks.filter(b=>b.url===same).length===1,'Delete permanently');
        $('q').value='';navigate('all');edit(pickedRows()[0]);$('filesBox').open=true;
        needs($('fileRows').textContent.includes('SnapshotNeedle'),'Open snapshot');
        $('editor').close();
        await $('workspace').onclick();await $('tool5').onclick();
        $('keepCopies').value='5';await $('saveOptions').onclick();
        const loaded=await bridge({op:'load'});
        needs(loaded.retention===5&&loaded.searches[0].query===query&&!loaded.fetchIcons,'Preferences after reload');
        needs($('tools').scrollWidth<=$('tools').clientWidth+1,'Protection layout');
        """, arguments: [:], in: nil, contentWorld: .page)
      try await capture("protection", width: 1240)
      lines.append("PASS WebKit search operators, snapshot index, saved search, drag handlers, bulk edits, tag rename, duplicate merge, link consent, purge, attachments and retention")

      for width in [390, 1240] {
        window.setContentSize(NSSize(width:width,height:800))
        _ = try await web.callAsyncJavaScript(
          """
          await switchTool(6);
          $('queryInput').value='tag:Both OR added:7d -is:favorite';
          $('queryInput').oninput();
          if (!$('ruleCount').textContent.includes('matching')) throw Error('Missing rule count');
          $('navFilter').value='Shelf';$('navFilter').oninput();
          if (!$('smartNav') || $('collectionsNav')) throw Error('Sidebar filter leaked');
          $('navFilter').value='';$('navFilter').oninput();
          const size=()=> $('tools').scrollWidth<=$('tools').clientWidth+1;
          if(!size())throw Error('Rules overflow');
          await switchTool(9);
          if(!$('runChecks').disabled || checkResults.size || !size()) throw Error('Health check consent or overflow');
          $('tools').scrollTop=0;
          await new Promise(resolve=>setTimeout(resolve,200));
          """,arguments:[:],in:nil,contentWorld:.page)
        try await capture("health-"+String(width),width:width)
        _ = try await web.callAsyncJavaScript(
          """
          await switchTool(4);
          $('withFiles').checked=true;
          await $('folderSync').onclick();
          if (!readButtons('fileOffer').length || $('enableAuto') || readButtons('fileOffer').some(b=>b.checked))
            throw Error('Missing manual file opt-in ' + toolStatus.textContent);
          if ($('tools').scrollWidth>$('tools').clientWidth+1) throw Error('File preview overflow');
          await $('cancelComparison').onclick();
          """,arguments:[:],in:nil,contentWorld:.page)
        lines.append("PASS WebKit smart collection, filtered sidebar, health and manual file review at "+String(width))
      }
      let mobileData = try Data(contentsOf: trial.appendingPathComponent("Demo.omedit"))
      let mobileToken = String(decoding: mobileData, as: UTF8.self)
      let mobilePage = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/OpenMarks-Mobile.html")
      let configuration = WKWebViewConfiguration()
      configuration.websiteDataStore = .nonPersistent()
      let mobileView = WKWebView(frame: NSRect(x:0, y:0, width:390, height:820), configuration:configuration)
      mobileView.loadFileURL(mobilePage, allowingReadAccessTo:mobilePage)
      for _ in 0..<120 {
        try await Task.sleep(nanoseconds:50_000_000)
        if !mobileView.isLoading, try await mobileView.evaluateJavaScript("typeof unlock==='function'") as? Bool == true { break }
      }
      let changed = try await mobileView.callAsyncJavaScript(
        """
        picked=token;
        $('password').value='OpenMarks demo 2026';
        await $('open').onclick();
        if(!book || book.entries.length!==11) throw Error('Mobile opening '+$('notice').textContent);
        edit();$('url').value='https://example.org/from-phone';$('title').value='From my phone';
        $('notes').value='A shared link';
        await $('save').onclick();
        if(!book || book.entries.length!==12)throw Error('Mobile edit '+$('notice').textContent);
        return encrypted;
        """,arguments:["token":mobileToken],in:nil,contentWorld:.page)
      guard let changed = changed as? String else { throw Failure("Missing mobile response") }
      try Data(changed.utf8).write(to:trial.appendingPathComponent("Return.omedit"))
      try mobileData.write(to:folder.appendingPathComponent("Demo.omedit"))
      _ = try await web.callAsyncJavaScript(
        """
        await switchTool(2);
        await $('reviewMobile').onclick();
        const picks=readButtons('mobilePick');
        if(picks.length!==1 || picks[0].checked) throw Error('Unexpected mobile selection '+toolStatus.textContent);
        picks[0].click();$('confirmMobile').click();
        await $('applyMobile').onclick();
        if(!toolStatus.textContent.includes('Applied 1 changes'))throw Error('Failed to accept '+toolStatus.textContent);
        await $('reviewMobile').onclick();
        if(readButtons('mobilePick').length || !toolBody.textContent.includes('No edits'))throw Error('Replayed mobile edit');
        $('tools').close();
        """,arguments:[:],in:nil,contentWorld:.page)
      lines.append("PASS Mac export, local WebKit mobile editing, encrypted return, unchecked preview, apply and repeat import")
      let file=trial.appendingPathComponent("Demo.omread")
      let bytes=try Data(contentsOf:file)
      let demo=try ReadingCopy.open(bytes,passphrase:"OpenMarks demo 2026")
      guard demo.entries.count==11, demo.entries.allSatisfy({$0.notes==nil && $0.page==nil && $0.tags != nil}) else{
        throw Failure("Unexpected selection in phone export.")
      }
      let reader=Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/OpenMarks-Reader.html")
      web.navigationDelegate=nil
      web.loadFileURL(reader,allowingReadAccessTo:reader)
      for _ in 0..<120{
        try await Task.sleep(nanoseconds:50_000_000)
        if !web.isLoading,try await web.evaluateJavaScript("typeof openFile==='function' && document.title==='OpenMarks Reader'") as? Bool==true{break}
      }
      try bytes.write(to:folder.appendingPathComponent("Demo.omread"))
      let token=String(decoding:bytes,as:UTF8.self)
      for width in [390,810,1240] {
        window.setContentSize(NSSize(width:width,height:820))
        let appearance=NSAppearance(named:width==810 ? .darkAqua:.aqua)
        window.appearance=appearance;web.appearance=appearance
        _=try await web.callAsyncJavaScript(
        """
        const pause=()=>new Promise(resolve=>setTimeout(resolve,100));
        const need=(value,label)=>{if(!value)throw Error(label)};
        need(typeof openFile==='function','Reader script did not load');
        need(window.crypto?.subtle,'Local Web Crypto is unavailable');
        need(document.documentElement.scrollWidth<=innerWidth,'Locked reader overflow');
        const file=new File([token],'Demo.omread');
        await openFile(file,'incorrect');
        need($('library').hidden&&!$('rows').children.length&&$('notice').textContent.length,'Wrong reader passphrase');
        await openFile(file,'OpenMarks demo 2026');
        need(!$('library').hidden&&$('rows').children.length===11,'Open reader '+$('notice').textContent);
        const first=$('rows').querySelector('details');
        first.open=true;
        $('search').value='this-term-is-absent-292';
        $('search').oninput();
        need($('rows').textContent.includes('No matches'),'Reader search');
        $('clear').click();document.activeElement.blur();
        await pause();
        need(document.documentElement.scrollWidth<=innerWidth,'Unlocked reader overflow');
        need(performance.getEntriesByType('resource').filter(r=>r.name.startsWith('http')).length===0,'Unexpected network entry');
        """,arguments:["token":token],in:nil,contentWorld:.page)
        try await capture("reader-"+String(width),width:width)
        _=try await web.callAsyncJavaScript(
        """
        $('close').click();
        if(!$('library').hidden||$('rows').children.length||$('password').value||$('name').textContent)throw Error('Reader lock');
        """,arguments:[:],in:nil,contentWorld:.page)
        lines.append("PASS local-file WebKit reader at "+String(width)+" px, password rejection, decryption, search, clear, layout, lock and no remote resource entries")
      }
      web.loadFileURL(mobilePage,allowingReadAccessTo:mobilePage)
      for _ in 0..<120 {
        try await Task.sleep(nanoseconds:50_000_000)
        if !web.isLoading, try await web.evaluateJavaScript("typeof unlock==='function'") as? Bool == true { break }
      }
      for width in [390,810,1240] {
        window.setContentSize(NSSize(width:width,height:820))
        let appearance=NSAppearance(named:width==810 ? .darkAqua:.aqua)
        window.appearance=appearance;web.appearance=appearance
        _ = try await web.callAsyncJavaScript(
          """
          picked=token;
          $('password').value='OpenMarks demo 2026';
          await $('open').onclick();
          if(!book || $('cards').children.length!==11)throw Error('Mobile display '+$('notice').textContent);
          $('search').value='nothing-appears-here';$('search').oninput();
          if($('cards').children.length)throw Error('Mobile filter');
          $('search').value='';$('search').oninput();
          await new Promise(resolve=>setTimeout(resolve,150));
          if(document.documentElement.scrollWidth>innerWidth)throw Error('Mobile overflow');
          """,arguments:["token":mobileToken],in:nil,contentWorld:.page)
        try await capture("mobile-"+String(width),width:width)
        _ = try await web.callAsyncJavaScript(
          """
          edit(0);lock();
          if(book||phrase||$('notes').value||$('cards').children.length)throw Error('Mobile lock');
          """,arguments:[:],in:nil,contentWorld:.page)
        lines.append("PASS mobile layout, search and lock at "+String(width)+" px")
      }
      window.setContentSize(NSSize(width:390,height:820))
      try await Task.sleep(nanoseconds:200_000_000)
      try await capture("reader-locked",width:390)

    } catch {
      let detail = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
      lines.append("ERROR " + (detail ?? error.localizedDescription))
    }
    try? lines.joined(separator: "\n").write(
      to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    NSApp.stop(nil)
    NSApp.postEvent(
      NSEvent.otherEvent(
        with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
  }
#endif
