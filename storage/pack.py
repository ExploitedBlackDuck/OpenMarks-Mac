"""Package only the offline tools. Never walk the working profile."""
from pathlib import Path
import shutil
import sys
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parent
FILES = ("Recovery.md","recover.py","Recover.ps1","schema.sql","verify_generation.py",
         "read_encrypted.py","Encryption.md","Read-me.txt","recover.sql")


def install(folder):
    folder.mkdir(exist_ok=False)
    for file in FILES:
        shutil.copyfile(ROOT/file,folder/file)


def archive(output):
    with ZipFile(output,"x",compression=ZIP_DEFLATED) as z:
        for name in FILES:
            z.write(ROOT/name,"Recovery/"+name)
    with ZipFile(output) as z:
        if z.testzip() or any(z.read("Recovery/"+name)!=(ROOT/name).read_bytes() for name in FILES):
            raise ValueError("Recovery packaging failed.")


if __name__=="__main__":
    archive(Path(sys.argv[1]))
