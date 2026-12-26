"""Stream the checked Boost archive without unpacking documentation or tests."""
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile

dest = Path(sys.argv[1])
count = 0
with tarfile.open(dest / "boost.tar.bz2", "r|bz2") as archive:
    for member in archive:
        path = PurePosixPath(member.name)
        if not member.isfile() or not path.is_relative_to("boost_1_86_0"):
            continue
        parts = path.parts[1:]
        if ".." in parts or "\\" in member.name or ":" in member.name:
            raise ValueError(member.name)
        if len(parts) > 1 and parts[0] not in ("boost", "tools", "libs"):
            continue
        if parts[0] in ("libs", "tools") and any(
            part in {"doc", "example", "examples", "test", "tests", "performance"}
            for part in parts[2:-1]
        ):
            continue
        target = dest / path
        target.parent.mkdir(parents=True, exist_ok=True)
        with archive.extractfile(member) as src, target.open("wb") as out:
            shutil.copyfileobj(src, out)
        count += 1
        if count % 5000 == 0:
            print(f"Extracted {count} files")
print(f"Extracted {count} Boost files")
