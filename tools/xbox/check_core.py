#!/usr/bin/env python3
"""Holds the C core of the XBOX transport to DELOS for Android's files, byte for byte.

    python3 tools/xbox/check_core.py                          the files against the recorded checksums (tools/test.sh)
    python3 tools/xbox/check_core.py --android <repository>   also against the recorded commit in a clone of DELOS for Android
    python3 tools/xbox/check_core.py --android <repository> --update <commit>   takes the files of that commit and records them

The core is changed in DELOS for Android first and taken over here. tools/xbox/core.sha256 holds the commit and the checksums; the same
file pins the submodule ThirdParty/libdatachannel by the checksum of its `git archive`, as DELOS for Android's build script does.

Standard library only. Tests: python3 -m unittest discover -s tools/xbox
"""
from __future__ import annotations

import argparse
import hashlib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / "Packages/DelosKit/Sources/CDelosXbox/core"
RECORD = ROOT / "tools/xbox/core.sha256"
SOURCE = "app/src/main/jni/xbox-transport/"
# What only Android's build uses: its make file, the JNI glue and the libraries built for it
LEFT_OUT = ("Android.mk", "xs_jni.cpp", "prebuilt/")
LIBRARY = ROOT / "ThirdParty/libdatachannel"
LIBRARY_SHA256 = "20b4ae53281cd3915ebf8d4f6384ebea6f9dc5713eb64b1c6b11a3d40d2a23c0"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def git(repository: Path, *arguments: str) -> bytes:
    return subprocess.run(["git", "-C", str(repository), *arguments], check=True, capture_output=True).stdout


def parse(record: str) -> tuple[str, dict[str, str]]:
    """The commit and the checksum of every file of a record."""
    commit, files = "", {}
    for line in record.splitlines():
        if line.startswith("# commit "):
            commit = line.removeprefix("# commit ").strip()
        elif line and not line.startswith("#"):
            checksum, name = line.split(maxsplit=1)
            files[name] = checksum
    return commit, files


def differences(recorded: dict[str, str], found: dict[str, str]) -> list[str]:
    """One line for every file that is missing, too many or another."""
    lines = []
    for name in sorted(recorded.keys() | found.keys()):
        if name not in found:
            lines.append(f"{name}: missing")
        elif name not in recorded:
            lines.append(f"{name}: not one of DELOS for Android's files")
        elif recorded[name] != found[name]:
            lines.append(f"{name}: differs")
    return lines


def ours() -> dict[str, str]:
    return {str(path.relative_to(CORE)): digest(path.read_bytes()) for path in CORE.rglob("*") if path.is_file() and path.name != ".DS_Store"}


def theirs(repository: Path, commit: str) -> dict[str, bytes]:
    names = git(repository, "ls-tree", "-r", "--name-only", commit, SOURCE).decode().splitlines()
    kept = [name.removeprefix(SOURCE) for name in names]
    return {name: git(repository, "show", f"{commit}:{SOURCE}{name}") for name in kept if not name.startswith(LEFT_OUT)}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--android", type=Path)
    parser.add_argument("--update", metavar="COMMIT")
    options = parser.parse_args()
    if options.update:
        if not options.android:
            parser.error("--update needs --android")
        commit = git(options.android, "rev-parse", options.update).decode().strip()
        files = theirs(options.android, commit)
        for name in ours().keys() - files.keys():
            (CORE / name).unlink()
        for name, data in files.items():
            (CORE / name).parent.mkdir(parents=True, exist_ok=True)
            (CORE / name).write_bytes(data)
        record = "".join(f"{digest(data)}  {name}\n" for name, data in sorted(files.items()))
        RECORD.write_text(f"# {SOURCE} of DELOS for Android (tools/xbox/check_core.py)\n# commit {commit}\n{record}", encoding="utf-8")
    commit, recorded = parse(RECORD.read_text(encoding="utf-8"))
    problems = differences(recorded, ours())
    if options.android:
        source = {name: digest(data) for name, data in theirs(options.android, commit).items()}
        problems += [f"{line} (against {commit[:9]})" for line in differences(source, ours())]
    if (LIBRARY / ".git").exists() and digest(git(LIBRARY, "archive", "--format=tar", "HEAD")) != LIBRARY_SHA256:
        problems.append("ThirdParty/libdatachannel: not the pinned source")
    print("\n".join(problems) if problems else f"xbox core: {len(recorded)} files as in {commit[:9]}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
