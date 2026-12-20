"""Desktop pilot. All writes to the working SQLite library go through the Rust worker."""
import json
import os
from pathlib import Path
import subprocess
from tempfile import NamedTemporaryFile
from uuid import uuid4

HERE = Path(__file__).resolve().parent
EXE = "openmarks.exe" if os.name == "nt" else "openmarks"
WORKER = HERE / EXE
if not WORKER.exists() and (HERE.parent / "Cargo.toml").is_file():
    WORKER = HERE.parent / "target" / "debug" / EXE


def execute(worker, op, db, *args, payload=None):
    flags = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
    result = subprocess.run([worker,op,db,*args],input=payload,capture_output=True,creationflags=flags)
    if result.returncode:
        raise ValueError(result.stderr.decode("utf-8","replace").strip() or "The storage worker stopped.")
    return result.stdout


def run(worker, op, db, *args, payload=None):
    raw = execute(worker, op, db, *args, payload=payload)
    if op in ("verify","publish"):
        return raw.decode("utf-8").rstrip("\r\n")
    return json.loads(raw)


def encode(data):
    return json.dumps(data,ensure_ascii=False,separators=(",",":")).encode()


def identity(folder):
    if folder.is_symlink() or getattr(folder,"is_junction",lambda:False)() or not folder.is_dir():
        raise ValueError("Choose a local directory without links.")
    info = folder.stat()
    return info.st_dev,info.st_ino


def matches(b, mode, text):
    if b["trashed"] is not None:
        include = mode == "Trash"
    elif b["status"] == "archived":
        include = mode == "Archived"
    else:
        include = mode == "All bookmarks" or (mode == "Favorites" and b["favorite"]) or (
            mode == "Unread" and b["status"] == "unread")
    if not include:
        return False
    fields = [b[k] for k in ("title","url","collection","description","notes")] + b["tags"]
    combined = " ".join(fields).casefold()
    return all(term in combined for term in text.casefold().split())


class Session:
    protected = False

    def __init__(self, folder, worker=WORKER):
        self.worker = worker
        self.folder = Path(folder).absolute()
        self.pin = identity(self.folder)
        self.db = self.folder / "Library.sqlite"
        self.marker = self.folder / "Preferences.json"
        self.state = None
        self.destination = None
        self.notice = ""

    @classmethod
    def create(cls, parent, archive=None, worker=WORKER):
        parent = Path(parent)
        identity(parent)
        if archive is not None:
            # Reject damaged input before creating a visible library.
            run(worker,"memory","-","stage",payload=bytes(8)+archive)
        folder = parent / ("OpenMarks-" + uuid4().hex[:12])
        folder.mkdir(mode=0o700)
        s = cls(folder,worker)
        s.state = run(s.worker,"init",s.db)
        if archive is not None:
            s.state = run(s.worker,"restore",s.db,payload=archive)
        s._mark()
        s.notice = "Recovered to a new local library." if archive else "Created a new local library."
        return s

    @classmethod
    def open(cls, folder, worker=WORKER):
        s = cls(folder,worker)
        marker = s._guard()
        state = run(s.worker,"resume",s.db)
        if state["library"] != marker["seenLibrary"] or state["revision"] < marker["seenRevision"]:
            raise ValueError("This library is older than its marker or has a different ID.")
        s.state = state
        s.notice = "Opened the local library. Choose a backup folder for this session."
        return s

    def _guard(self):
        if identity(self.folder) != self.pin or self.marker.is_symlink() or not self.marker.is_file():
            raise ValueError("Choose an intact desktop pilot folder with Preferences.json.")
        marker = json.loads(self.marker.read_bytes())
        if (marker.get("desktopPilot") != 1 or marker.get("protected") or
                os.path.lexists(self.folder/"Library.omlock") or not self.db.is_file() or self.db.is_symlink() or
                type(marker.get("seenRevision")) is not int or not isinstance(marker.get("seenLibrary"),str)):
            raise ValueError("Open a pilot library. Use Recover for a copy from another edition.")
        if self.state and (marker["seenLibrary"] != self.state["library"] or
                           marker["seenRevision"] > self.state["revision"]):
            raise ValueError("This library changed. Reopen it before editing.")
        return marker

    def _mark(self):
        data = dict(desktopPilot=1, initialized=True, seenLibrary=self.state["library"],
                    seenRevision=self.state["revision"])
        with NamedTemporaryFile(dir=self.folder,delete=False) as f:
            temp = Path(f.name)
            f.write(encode(data))
            f.flush()
            os.fsync(f.fileno())
        try:
            os.replace(temp,self.marker)
        finally:
            temp.unlink(missing_ok=True)

    def change(self, op, **values):
        self._guard()
        request = dict(values, op=op, library=self.state["library"], revision=self.state["revision"])
        state = run(self.worker,"apply",self.db,payload=encode(request))
        self.state = state
        self.notice = f'Saved revision {state["revision"]} locally.'
        try:
            self._mark()
        except OSError:
            self.notice += " Couldn’t update the revision marker. Check the folder before closing."
        self._after_save()

    def _after_save(self):
        if self.destination:
            try:
                self._publish(*self.destination)
            except (ValueError,OSError):
                self.notice += " Backup unavailable. The last verified copy may be older. Choose Backup to retry."
            else:
                self.notice += " Backup verified."

    def _publish(self, folder, pin):
        self._guard()
        if identity(folder) != pin:
            raise ValueError("Backup folder changed. Choose a destination again.")
        args = [folder]
        if os.name == "posix":
            args.append(f"{pin[0]}:{pin[1]}")
        wanted = {k:self.state[k] for k in ("library","revision")}
        if run(self.worker,"identity",self.db) != wanted:
            raise ValueError("The library changed. Reopen it first.")
        run(self.worker,"publish",self.db,*args)
        run(self.worker,"verify",self.db,*args)
        if identity(folder) != pin or run(self.worker,"identity",self.db) != wanted:
            raise ValueError("The library or backup folder changed during verification.")

    def backup(self, folder):
        folder = Path(folder).absolute()
        pin = identity(folder)
        if folder.resolve().is_relative_to(self.folder.resolve()):
            raise ValueError("Choose a backup directory outside the working library.")
        self._publish(folder,pin)
        self.destination = (folder,pin)
        kind = "Encrypted backup" if self.protected else "Plaintext backup"
        self.notice = f'{kind} verified at revision {self.state["revision"]}. Saves update it until you close.'

    def _archive(self):
        self._guard()
        data = run(self.worker,"export",self.db)
        header = data["library"][0]
        if (header["library_id"],header["revision"]) != (self.state["library"],self.state["revision"]):
            raise ValueError("Reopen the latest local library before exporting.")
        return data

    def export(self, target, *, allow_plaintext=False):
        if self.protected and not allow_plaintext:
            raise ValueError("Confirm writing an unencrypted full archive.")
        data = self._archive()
        target = Path(target)
        if target.resolve().is_relative_to(self.folder.resolve()):
            raise ValueError("Choose an export outside the working library.")
        with target.open("xb") as f:
            f.write(encode(data))
            f.flush()
            os.fsync(f.fileno())
        if json.loads(target.read_bytes()) != data:
            raise ValueError("Check the export. Its contents couldn't be verified.")
        self.notice = "Full JSON export verified."
