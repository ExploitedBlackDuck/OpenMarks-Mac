"""Build the pilot using the current host's Rust toolchain. No network calls."""
import argparse
from pathlib import Path
import platform
import os
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

BASE = Path(__file__).resolve().parent
ROOT = BASE.parent
sys.path.insert(0,str(ROOT/"storage"))
from pack import install


def build():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--sqlite",type=Path,help="Windows only. Path to the x64 SQLite DLL from the official distribution.")
    args.add_argument("--output",type=Path,help="A new ZIP path. Defaults to a path under target.")
    options = args.parse_args()
    system = platform.system()
    arch = platform.machine().lower()
    if system not in ("Linux","Windows","Darwin"):
        args.error("This pilot targets Linux and Windows, with macOS for development tests.")
    if system=="Windows" and (not options.sqlite or not options.sqlite.is_file() or arch not in ("amd64","x86_64")):
        args.error("Build on a Windows x64 host and pass --sqlite pointing to sqlite3.dll.")
    if system=="Darwin" and arch!="arm64":
        args.error("Mac tests are limited to Apple silicon.")
    if not sys.version_info >= (3,10):
        args.error("Python 3.10 or newer is required.")
    import tkinter
    print(system, arch, "Python",platform.python_version(),"Tk",tkinter.TkVersion)
    output = options.output or ROOT/"target"/f"OpenMarks-Pilot-{system}-{arch}.zip"
    binary = "openmarks.exe" if system=="Windows" else "openmarks"
    if output.exists():
        args.error("Choose a new output file.")
    with TemporaryDirectory() as tmp:
        stage = Path(tmp)/"OpenMarks"
        stage.mkdir()
        target = Path(tmp)/"cargo"
        subprocess.run(["cargo","build","--release","--locked","--offline","--target-dir",target],
                       cwd=ROOT,check=True)
        shutil.copy2(target/"release"/binary,stage/binary)
        if system=="Windows":
            shutil.copy2(options.sqlite,stage/"sqlite3.dll")
        for file in ("OpenMarks.py","session.py","protected.py","check.py","README.md"):
            shutil.copy2(BASE/file,stage/file)
        install(stage/"Recovery")
        output.parent.mkdir(parents=True,exist_ok=True)
        with ZipFile(output,"x",compression=ZIP_DEFLATED) as z:
            for path in sorted(stage.rglob("*")):
                if path.is_file():
                    z.write(path,path.relative_to(stage.parent))
        test = Path(tmp)/"extracted"
        with ZipFile(output) as z:
            z.extractall(test)
        app = test/"OpenMarks"
        if os.name != "nt":
            (app/binary).chmod(0o700)
        try:
            subprocess.run([sys.executable,"-B","check.py"],cwd=app,check=True)
            subprocess.run([sys.executable,"-B","-c","import OpenMarks"],cwd=app,check=True)
        except BaseException:
            output.unlink(missing_ok=True)
            raise
    print("PASS extracted pilot and desktop module import")
    print(output)


if __name__=="__main__":
    build()
