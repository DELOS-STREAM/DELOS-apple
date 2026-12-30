#!/usr/bin/env python3
"""Checks that a built product holds nothing of XBOX play: no code, no text, no address (docs/XBOX.md, "The switches").

    python3 tools/xbox/check_absent.py <DELOS.app> [...]            a build with DELOS_XBOX=0, or a Release build without the variable
    python3 tools/xbox/check_absent.py --present <DELOS.app> [...]  a build with it: every trace has to be found, or this list is out of date
    python3 tools/xbox/check_absent.py --without-cloud <DELOS.app>  a build with DELOS_XBOX=1 DELOS_XBOX_CLOUD=0

Every file of the product is read, binaries included. The word XBOX alone is no trace: DELOS plays with an XBOX controller in every build."""
import argparse
import pathlib
import sys

# What only the console part holds: its module, the C core, the libraries under it, the service's addresses.
# Texts of up to 15 characters are no use here: optimized Swift keeps them inside its instructions
CONSOLE = {
    "the module": b"DelosXbox",
    "the C core": b"xs_create",
    "libdatachannel": b"PeerConnection",
    "usrsctp": b"usrsctp",
    "libsrtp": b"srtp_protect",
    "libjuice": b"juice_",
    "the libraries' licences": b"github.com/paullouisageneau",
    "the service": b"xboxlive.com",
    "the sign-in": b"login.microsoftonline.com",
    "the client id": b"1f907974-e22b-4810-a9de-d9647380c97e",
}
CLOUD = {
    "the cloud's catalogue": b"catalog.gamepass.com",
    "the plan's hours": b"contentaccess.exp.xboxservices.com",
    "the Store": b"http://mp.microsoft.com/",
}
# The interface's texts; a build may not show their keys either
TEXT_KEYS = {"a text of the interface": b"xbox_"}


def traces(root: pathlib.Path, names: dict[str, bytes]) -> dict[str, set[str]]:
    """The names found below `root`, each with the files that hold it."""
    found: dict[str, set[str]] = {}
    files = [root] if root.is_file() else sorted(p for p in root.rglob("*") if p.is_file() and not p.is_symlink())
    for file in files:
        data = file.read_bytes()
        # Compiled .strings are property lists, whose texts are ASCII or UTF-16 as the files have them
        for name, needle in names.items():
            if needle in data or needle.decode().encode("utf-16-be") in data or needle.decode().encode("utf-16-le") in data:
                found.setdefault(name, set()).add(str(file.relative_to(root)) if file != root else file.name)
    return found


def problems(root: pathlib.Path, present: bool = False, cloud: bool = True) -> list[str]:
    if present:
        missing = (CONSOLE | (CLOUD if cloud else {})).keys() - traces(root, CONSOLE | CLOUD).keys()
        return [f"{name}: not found, though this build should have it" for name in sorted(missing)]
    forbidden = CLOUD if not cloud else CONSOLE | CLOUD | TEXT_KEYS
    return [f"{name}: in {', '.join(sorted(files)[:3])}" for name, files in sorted(traces(root, forbidden).items())]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--present", action="store_true")
    mode.add_argument("--without-cloud", action="store_true")
    parser.add_argument("products", nargs="+", type=pathlib.Path)
    arguments = parser.parse_args()
    failed = False
    for product in arguments.products:
        if not product.exists():
            print(f"check_absent: {product} is not there", file=sys.stderr)
            return 1
        found = problems(product, arguments.present, not arguments.without_cloud)
        for problem in found:
            print(f"check_absent: {product.name}: {problem}", file=sys.stderr)
        failed = failed or bool(found)
    if not failed:
        print("check_absent: OK")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
