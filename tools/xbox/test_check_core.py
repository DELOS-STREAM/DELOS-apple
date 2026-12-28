import unittest

import check_core


class CheckCoreTest(unittest.TestCase):
    def test_reads_the_commit_and_the_files(self):
        self.assertEqual(check_core.parse("# words\n# commit abc\n11  a.c\n22  tests/b.c\n"), ("abc", {"a.c": "11", "tests/b.c": "22"}))

    def test_tells_every_kind_of_difference(self):
        self.assertEqual(check_core.differences({"a": "1", "b": "2", "c": "3"}, {"a": "1", "b": "9", "d": "4"}),
                         ["b: differs", "c: missing", "d: not one of DELOS for Android's files"])


if __name__ == "__main__":
    unittest.main()
