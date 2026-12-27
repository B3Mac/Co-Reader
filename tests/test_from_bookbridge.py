"""Tests for tools/from_bookbridge.py."""
import io
import os
import struct
import sys
import tarfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import from_bookbridge as fb  # noqa: E402


class WordTimes(unittest.TestCase):
    TEXT = "One two -- three four.\n\nFive six"

    def at(self, word):
        return self.TEXT.index(word)

    def test_times(self):
        words, heard, direct = fb.word_times(
            self.TEXT, [(self.at("One"), 1.0), (self.at("three"), 3.0), (self.at("Five"), 9.0)])
        self.assertEqual(words, ["One", "two", "three", "four.", "Five", "six"])   # the dash is no word
        self.assertEqual(direct, 3)
        self.assertEqual((heard[0], heard[2], heard[4], heard[5]), (1.0, 3.0, 9.0, 9.0))
        self.assertTrue(1.0 < heard[1] < 3.0 and 3.0 < heard[3] < 9.0)

    def test_far_apart_anchors_are_not_filled_in(self):
        _w, heard, _d = fb.word_times(self.TEXT, [(self.at("One"), 1.0), (self.at("six"), 500.0)])
        self.assertEqual(heard, [1.0] * 5 + [500.0])

    def test_never_goes_back(self):
        _w, heard, _d = fb.word_times(self.TEXT, [(self.at("One"), 5.0), (self.at("two"), 2.0)])
        self.assertEqual(heard, sorted(heard))

    def test_before_the_first_anchor(self):
        _w, heard, direct = fb.word_times(self.TEXT, [(self.at("four"), 7.0)])
        self.assertEqual((heard, direct), ([7.0] * 6, 1))

    def test_tar(self):
        out = io.BytesIO()
        fb.timing_tar("My Book", ["a", "b"], [0.5, 1.25], out)
        out.seek(0)
        with tarfile.open(fileobj=out) as t:
            self.assertEqual(t.extractfile("My Book.words.txt").read(), b"a\nb\n")
            self.assertEqual(struct.unpack("<2I", t.extractfile("My Book.words.bin").read()), (500, 1250))


if __name__ == "__main__":
    unittest.main()
