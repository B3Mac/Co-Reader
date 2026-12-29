import os
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))
import check_timing  # noqa: E402


class CheckTiming(unittest.TestCase):
    def files(self, words, times):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        txt = os.path.join(d.name, "B.words.txt")
        with open(txt, "w", encoding="utf-8") as f:
            f.write("".join(w + "\n" for w in words))
        with open(os.path.join(d.name, "B.words.bin"), "wb") as f:
            f.write(b"".join(struct.pack("<I", t) for t in times))
        return txt

    def wrong(self, words, times):
        return check_timing.problems(self.files(words, times))[2]

    def test_sound(self):
        self.assertEqual(self.wrong(["Down,", "down."], [1000, 90000]), [])

    def test_finds_what_is_wrong(self):
        self.assertIn("2 words but 1.00 times", self.wrong(["a", "b"], [90000])[0])
        self.assertIn("go back at 1", self.wrong(["a", "b", "c"], [80000, 70000, 90000])[0])
        self.assertIn("one word per line", self.wrong(["a b", "c"], [80000, 90000])[0])
        self.assertIn("milliseconds", self.wrong(["a", "b"], [1, 40])[0])

    def test_ends_with_a_code(self):
        self.assertEqual(check_timing.main([self.files(["a", "b"], [1000, 90000]), "--at", "5"]), 0)
        self.assertEqual(check_timing.main([self.files(["a", "b"], [90000])]), 1)


if __name__ == "__main__":
    unittest.main()
