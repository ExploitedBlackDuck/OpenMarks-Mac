"""Encrypted pilot storage. Only the in-memory Rust worker handles bookmark writes."""
from contextlib import contextmanager
from hashlib import sha256
import os
from pathlib import Path
import sys
from tempfile import NamedTemporaryFile
from uuid import uuid4

from session import HERE, Session, WORKER, encode, execute, identity
sys.path.insert(0, str(HERE/"Recovery" if (HERE/"Recovery").is_dir() else HERE.parent/"storage"))
from recover import (LIMIT, SIDE, check_identity, checksum, decode, exists, portable,
                     read_file, regular, require, validate)


class Protection:
    """Match the v1 Mac envelope. Keep only the two purpose-specific keys."""
    def __init__(self, password, salt):
        try:
            from cryptography.exceptions import InvalidTag
            from cryptography.hazmat.primitives.ciphers.aead import AESGCM
            from cryptography.hazmat.primitives.hashes import SHA256
            from cryptography.hazmat.primitives.kdf.argon2 import Argon2id
            from cryptography.hazmat.primitives.kdf.hkdf import HKDF
        except ImportError as exc:
            raise ValueError("Install Python cryptography with Argon2id to use encrypted libraries.") from exc
        require(len(salt) == 16 and password, "A passphrase and library salt are required.")
        self.header = b"OMLOCK01" + salt
        self.invalid_tag = InvalidTag
        master = Argon2id(salt=salt, length=32, iterations=3, lanes=4, memory_cost=65536).derive(
            password.encode("utf-8"))
        self.keys = {purpose: AESGCM(HKDF(algorithm=SHA256(), length=32, salt=salt,
                     info=b"OpenMarks/1/" + purpose).derive(master)) for purpose in (b"local", b"backup")}

    def seal(self, purpose, prefs, doc):
        payload = encode(prefs) + b"\n" + doc
        require(len(payload) + 52 <= LIMIT, "Encrypted file exceeds 256 MiB. Reduce its size.")
        nonce = os.urandom(12)
        blob = self.header + nonce + self.keys[purpose].encrypt(nonce, payload, self.header)
        require(self.decrypt(purpose, blob) == payload, "Encrypted data didn't verify.")
        return blob

    def decrypt(self, purpose, raw):
        require(52 <= len(raw) <= LIMIT and raw[:24] == self.header, "Invalid encrypted file.")
        try:
            return self.keys[purpose].decrypt(raw[24:36], raw[36:], self.header)
        except self.invalid_tag as exc:
            raise ValueError("Wrong passphrase, incorrect file type or damaged data.") from exc


def unlock(raw, password, purpose):
    require(raw.startswith(b"OMLOCK01") and len(raw) >= 52, "Choose an encrypted OpenMarks file.")
    key = Protection(password, raw[8:24])
    settings, sep, doc = key.decrypt(purpose, raw).partition(b"\n")
    require(sep, "Missing encrypted library.")
    prefs, data = decode(settings), decode(doc)
    paths = validate(data)
    header = data["library"][0]
    check_identity(prefs, header)
    return key, doc, portable(prefs, header["library_id"], paths)


def memory(worker, op, doc=b"", message=b""):
    raw = execute(worker, "memory", "-", op, payload=len(doc).to_bytes(8,"big") + doc + message)
    if op in ("init","apply"):
        state, sep, fresh = raw.rstrip(b"\r\n").partition(b"\n")
        require(sep and fresh, "Missing updated library.")
        return decode(state), fresh
    return decode(raw)


@contextmanager
def writer(folder):
    # The handle stays open across the generation check and replacement.
    # OS locks are released if a cooperating pilot process exits unexpectedly.
    lock = folder/".openmarks-write"
    if exists(lock):
        regular(lock)
    with lock.open("a+b") as handle:
        try:
            if os.name == "nt":
                import msvcrt
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise ValueError("Another save is in progress or the folder can't be locked.") from exc
        yield


def write_verified(path, payload, guard, *, replace):
    # Only ciphertext and the minimal, non-secret marker take this path.
    temp = None
    try:
        with NamedTemporaryFile(dir=path.parent, delete=False) as stream:
            temp = Path(stream.name)
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        require(read_file(temp) == payload, "The staged file couldn't be verified.")
        guard()
        if replace:
            os.replace(temp, path)
        else:
            # Exclusive publication. Never overwrite an existing backup.
            os.link(temp, path)
        require(read_file(path) == payload, "The saved file couldn't be verified. Reopen before editing.")
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)


class ProtectedSession(Session):
    protected = True

    def __init__(self, folder, worker=WORKER):
        super().__init__(folder, worker)
        self.sealed = self.folder/"Library.omlock"
        self.digest = self.doc = self.key = None
        self.settings = {}

    @classmethod
    def create(cls, parent, password, archive=None, prefs=None, worker=WORKER):
        require(len(password) >= 12, "Use at least 12 characters for the new passphrase.")
        key = Protection(password, os.urandom(16))
        if archive is None:
            state, doc = memory(worker, "init")
            settings = {}
        else:
            data = decode(archive)
            paths = validate(data)
            header = data["library"][0]
            settings = portable(prefs, header["library_id"], paths) or {}
            if prefs:
                check_identity(prefs, header)
            state, doc = memory(worker, "inspect", archive), archive
        return cls._new(parent, worker, key, state, doc, settings)

    @classmethod
    def restore(cls, parent, source, password, worker=WORKER, *, reviewed=None):
        """Restore a Mac or pilot backup without writing a decrypted staging file."""
        file = Path(source)
        if file.is_dir():
            require(reviewed is not None, "Review the entire closed profile first.")
            file = file/"Library.omlock"
        purpose = b"local" if file.name == "Library.omlock" else b"backup"
        key, doc, prefs = unlock(read_file(file), password, purpose)
        if reviewed is not None:
            require((decode(doc), prefs) == reviewed, "The source changed. Preview it again.")
        return cls._new(parent, worker, key, memory(worker, "inspect", doc), doc, prefs)

    @classmethod
    def _new(cls, parent, worker, key, state, doc, prefs):
        parent = Path(parent)
        identity(parent)
        folder = parent/("OpenMarks-" + uuid4().hex[:12])
        folder.mkdir(mode=0o700)
        session = cls(folder, worker)
        session.key = key
        session._settings(prefs)
        session._save(state, doc)
        return session

    def _settings(self, prefs):
        self.settings = {k:prefs.get(k, []) for k in ("profiles", "searches")}

    def _directory(self):
        require(identity(self.folder) == self.pin, "The library folder changed. Reopen the original.")
        require(not any(exists(self.folder/("Library.sqlite"+suffix)) for suffix in ("",*SIDE)),
                "Both protected and plaintext data are present. Keep both and recover separately.")

    def _marker(self):
        marker = decode(read_file(self.marker, 16384))
        require(marker.get("desktopPilot") == 1 and marker.get("protected") is True
                and isinstance(marker.get("seenLibrary"),str) and type(marker.get("seenRevision")) is int,
                "Select a protected desktop pilot folder. Recover other copies separately.")
        return marker

    @classmethod
    def open(cls, folder, password, worker=WORKER):
        s = cls(folder, worker)
        s._directory()
        marker = s._marker()
        raw = read_file(s.sealed)
        key, doc, settings = unlock(raw, password, b"local")
        state = memory(worker, "inspect", doc)
        check_identity(marker, {"library_id":state["library"], "revision":state["revision"]})
        s.key, s.doc, s.digest, s.state = key, doc, sha256(raw).hexdigest(), state
        s._settings(settings)
        s._guard()
        s.notice = "Encrypted library unlocked. Choose a backup folder for this session."
        if marker["seenRevision"] < state["revision"]:
            s.notice += " The revision marker is behind. Verify your last change."
        return s

    def _guard(self):
        require(self.key is not None, "Unlock the library first.")
        self._directory()
        if self.digest is None:
            require(not exists(self.sealed) and not exists(self.marker), "The destination changed.")
        else:
            marker = self._marker()
            check_identity(marker, {"library_id":self.state["library"],"revision":self.state["revision"]})
            require(checksum(self.sealed) == self.digest, "The library changed. Reopen before editing.")

    def _save(self, state, doc):
        marker = dict(desktopPilot=1, protected=True, initialized=True,
                      seenLibrary=state["library"], seenRevision=state["revision"])
        prefs = dict(self.settings, **marker, profileLibrary=state["library"])
        blob = self.key.seal(b"local", prefs, doc)
        with writer(self.folder):
            self._guard()
            first = self.digest is None
            write_verified(self.sealed, blob, self._guard, replace=not first)
            self.state, self.doc, self.digest = state, doc, sha256(blob).hexdigest()
            self.notice = f'Saved encrypted revision {state["revision"]} locally.'
            try:
                write_verified(self.marker, encode(marker), self._directory, replace=not first)
            except (OSError,ValueError):
                self.notice += " Revision marker failed. Keep Library.omlock and recover before closing."

    def change(self, op, **values):
        self._guard()
        request = dict(values, op=op, library=self.state["library"], revision=self.state["revision"])
        state, doc = memory(self.worker, "apply", self.doc, encode(request))
        self._save(state, doc)
        self._after_save()

    def _archive(self):
        self._guard()
        return decode(self.doc)

    def _publish(self, folder, pin):
        def check():
            self._guard()
            require(identity(folder) == pin, "The backup folder changed. Choose a destination again.")
        check()
        suffix = sha256(self.state["library"].encode()).hexdigest()[:16]
        name = f'OpenMarks-{suffix}-{self.state["revision"]}-{uuid4()}.omlock'
        payload = self.key.seal(b"backup", self.settings, self.doc)
        write_verified(folder/name, payload, check, replace=False)
        check()

    def lock(self):
        self.key = self.doc = self.state = self.destination = None
        self.settings.clear()
        self.notice = "Locked. Reopen the library to unlock it."
