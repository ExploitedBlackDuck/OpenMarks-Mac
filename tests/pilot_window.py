"""Opt-in widget test. Run with a display and the path of an extracted desktop pilot."""
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch

sys.path.insert(0, str(Path(sys.argv[1]).resolve()))
from OpenMarks import Desktop, Session, tk, ttk, messagebox, filedialog, simpledialog


def descend(widget, kind):
    for child in widget.winfo_children():
        if isinstance(child, kind):
            yield child
        yield from descend(child, kind)


def exercise(root, folder):
    errors = []
    root.report_callback_exception = lambda typ, err, trace: errors.append(str(err))
    ui = Desktop(root)

    def check():
        root.update()
        assert not errors, errors

    def select():
        ui.list.selection_set(ui.list.get_children()[0])
        check()

    def enter(edit=False):
        windows = list(descend(root, tk.Toplevel))
        assert len(windows) == 1
        window = windows[0]
        url, title, collection, tags, description, notes = list(descend(window, tk.Text))
        if not edit:
            url.insert("1.0", "https://example.org/test?x=a%2Fb#note")
            title.insert("1.0", "Reference")
            tags.insert("1.0", "A\nB")
        notes.insert("end-1c", "東京" if edit else "Note")
        save = next(b for b in descend(window, ttk.Button) if b.cget("text") == "Save")
        print("Saving edited record" if edit else "Saving new record",flush=True)
        save.invoke()
        check()
        assert not window.winfo_exists()

    check()
    print("Pilot window ready", flush=True)
    assert ui.add.instate(["disabled"])
    with patch.object(filedialog, "askdirectory", return_value=str(folder)), \
            patch.object(messagebox, "askyesnocancel", return_value=False):
        ui.new()
    check()
    print("Library created",flush=True)
    ui.add.invoke()
    enter()
    select()
    ui.commands["Edit"].invoke()
    enter(True)
    ui.query.set("東京")
    check()
    assert len(ui.index) == 1
    ui.query.set("not-a-match")
    check()
    assert not ui.index
    ui.query.set("")
    select()
    ui.commands["Favorite"].invoke()
    ui.mode.set("Favorites")
    ui.refresh()
    select()
    ui.commands["Trash"].invoke()
    check()
    assert not ui.index
    ui.mode.set("Trash")
    ui.refresh()
    select()
    assert ui.commands["Trash"].cget("text") == "Restore" and ui.commands["Edit"].instate(["disabled"])
    ui.commands["Trash"].invoke()
    check()
    assert not ui.index
    ui.use(Session.open(ui.session.folder))
    check()
    row, = ui.index.values()
    assert row["favorite"] and row["notes"] == "Note東京" and row["tags"] == ["A","B"]
    assert row["url"].endswith("x=a%2Fb#note")
    select()
    for size in ("748x495", "952x650"):
        root.geometry(size)
        check()
        for control in (ui.list, ui.search, ui.add, ui.export, ui.backup, ui.lock_button, ui.next, ui.prev, *ui.commands.values()):
            assert control.winfo_ismapped() and control.winfo_width() > 1, (size, control)
            assert control.winfo_height() >= min(control.winfo_reqheight(), 40), (size, control, control.winfo_height())
    assert ui.lock_button.instate(["disabled"])
    password = "test window passphrase"
    with patch.object(filedialog, "askdirectory", return_value=str(folder)), \
            patch.object(messagebox, "askyesnocancel", return_value=True), \
            patch.object(simpledialog, "askstring", side_effect=[password,password]):
        ui.new()
    check()
    assert ui.session.protected and not ui.session.db.exists()
    ui.add.invoke()
    enter()
    ui.query.set("Reference")
    select()
    assert ui.lock_button.instate(["!disabled"])
    with patch.object(messagebox, "askokcancel", return_value=False), \
            patch.object(filedialog, "asksaveasfilename") as panel:
        ui.export.invoke()
        panel.assert_not_called()
    stored = ui.session
    ui.lock_button.invoke()
    check()
    assert stored.key is None and not ui.session and not ui.index and not ui.list.get_children()
    assert not ui.query.get() and not ui.location.cget("text") and "example.org" not in ui.detail.cget("text")
    with patch.object(filedialog, "askdirectory", return_value=str(stored.folder)), \
            patch.object(simpledialog, "askstring", return_value=password):
        ui.open()
    check()
    copies = Path(folder)/"Copies"
    copies.mkdir()
    with patch.object(filedialog, "askdirectory", return_value=str(copies)):
        ui.backup.invoke()
    check()
    backup, = copies.glob("*.omlock")
    with patch.object(messagebox,"askyesnocancel",return_value=False), \
            patch.object(messagebox,"askokcancel",return_value=True), \
            patch.object(filedialog,"askopenfilename",return_value=str(backup)), \
            patch.object(simpledialog,"askstring",return_value=password), \
            patch.object(filedialog,"askdirectory",return_value=str(folder)):
        ui.recover()
    check()
    assert ui.session.protected and ui.session.folder != stored.folder
    assert len(ui.index)==1 and next(iter(ui.index.values()))["title"]=="Reference"
    print("PASS encrypted Tk creation, edit, cancel plaintext export, lock, unlock, backup and restore")
    print("PASS Tk", root.tk.call("info","patchlevel"), "pilot window, editor, search, favorite, Trash, restore, reopen and two window sizes")


if __name__ == "__main__":
    os.umask(0o077)
    with TemporaryDirectory() as folder, patch.object(messagebox, "showerror", side_effect=AssertionError("Unexpected error dialog")):
        print("Creating a temporary Tk window", flush=True)
        root = tk.Tk()
        try:
            exercise(root, folder)
        finally:
            root.destroy()
