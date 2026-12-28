import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
LIBRARY = ROOT / "ThirdParty/libdatachannel"
BUNDLED = ROOT / "Packages/DelosKit/Sources/DelosXbox/Licenses"
# The text the app carries, where it comes from
TEXTS = {
    "libdatachannel-MPL-2.0.txt": LIBRARY / "LICENSE",
    "libjuice-MPL-2.0.txt": LIBRARY / "deps/libjuice/LICENSE",
    "libSRTP-BSD-3-Clause.txt": LIBRARY / "deps/libsrtp/LICENSE",
    "usrsctp-BSD-3-Clause.txt": LIBRARY / "deps/usrsctp/LICENSE.md",
    "plog-MIT.txt": LIBRARY / "deps/plog/LICENSE",
}


class LicensesTest(unittest.TestCase):
    def test_the_app_carries_the_libraries_own_texts(self):
        self.assertEqual({p.name for p in BUNDLED.iterdir()}, TEXTS.keys() | {"Sources.txt"})
        for name, source in TEXTS.items():
            self.assertEqual((BUNDLED / name).read_bytes(), source.read_bytes(), name)

    def test_the_sources_named_are_those_that_are_built(self):
        named = set(re.findall(r"/tree/([0-9a-f]{40})", (BUNDLED / "Sources.txt").read_text()))
        built = {subprocess.check_output(["git", "-C", source.parent, "rev-parse", "HEAD"], text=True).strip() for source in TEXTS.values()}
        self.assertEqual(named, built)


if __name__ == "__main__":
    unittest.main()
