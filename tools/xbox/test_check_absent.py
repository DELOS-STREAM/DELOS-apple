import pathlib
import tempfile
import unittest

import check_absent


class CheckAbsentTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.folder.name)
        (self.root / "sub").mkdir()
        self.binary = self.root / "sub" / "DELOS"

    def tearDown(self):
        self.folder.cleanup()

    def test_a_controllers_name_is_no_trace(self):
        self.binary.write_bytes(b"\x00XBOX Wireless Controller\x00GCXboxGamepad\x00")
        self.assertEqual(check_absent.problems(self.root), [])

    def test_code_texts_and_addresses_are_found_in_every_file(self):
        self.binary.write_bytes(b"\xcf\xfa\x00_xs_create\x00")
        (self.root / "Localizable.strings").write_bytes("xbox_title".encode("utf-16-be"))
        (self.root / "x.json").write_text("https://catalog.gamepass.com/v3")
        self.assertEqual(check_absent.problems(self.root),
                         ["a text of the interface: in Localizable.strings", "the C core: in sub/DELOS", "the cloud's catalogue: in x.json"])

    def test_a_build_with_it_has_every_trace(self):
        everything = check_absent.CONSOLE | check_absent.CLOUD
        self.binary.write_bytes(b"\x00".join(everything.values()))
        self.assertEqual(check_absent.problems(self.root, present=True), [])
        self.binary.write_bytes(b"\x00".join(check_absent.CONSOLE.values()))
        self.assertEqual(len(check_absent.problems(self.root, present=True)), len(check_absent.CLOUD))
        self.assertEqual(check_absent.problems(self.root, cloud=False), [])


if __name__ == "__main__":
    unittest.main()
