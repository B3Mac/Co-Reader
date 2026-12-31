"""Tests for tools/package.py. Run from the repository root:
    python3 -m unittest discover -s tests
"""
import os
import shutil
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import package  # noqa: E402


class PackageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.data = os.path.join(self.tmp, "data")
        os.makedirs(self.data)
        for ext in ("words.txt", "words.bin", "report.txt"):
            with open(os.path.join(self.data, "My Book." + ext), "w") as f:
                f.write("x")
        self.ffmpeg = os.path.join(self.tmp, "ffmpeg-armhf")
        with open(self.ffmpeg, "w") as f:
            f.write("bin")
        self.out = os.path.join(self.tmp, "out.zip")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def entries(self):
        with zipfile.ZipFile(self.out) as z:
            return {i.filename: (i.external_attr >> 16) & 0o777 for i in z.infolist()}

    def test_plugin_only(self):
        package.build(self.out)
        names = self.entries()
        plugin = "koreader/plugins/coreader.koplugin/"
        for n in ("main.lua", "immersive_panels.lua", "LICENSE", "icons/home.svg", "icons/underline.svg"):
            self.assertIn("koreader/plugins/immersive.koplugin/" + n, names)
        for f in ("main.lua", "_meta.lua", "coreader_player.sh", "coreader_text.lua",
                  "coreader_clock.lua", "coreader_l10n.lua", "coreader_ui.lua", "coreader_panels.lua",
                  "coreader_sync.lua", "coreader_abs.sh", "LICENSE",
                  "icons/play.svg", "icons/exit.svg"):
            self.assertIn(plugin + f, names)
        self.assertEqual(names[plugin + "coreader_player.sh"], 0o755)
        self.assertEqual(sorted(n for n in names if n.startswith("co-reader/")),
                         ["co-reader/autostart/" + n for n in ("immersive.conf", "setup.sh", "start.sh")])

    def test_library_tile(self):
        package.build(self.out)
        self.assertEqual(self.entries()["documents/Immersive Reader.sh"], 0o755)
        with zipfile.ZipFile(self.out) as z:
            lines = z.read("documents/Immersive Reader.sh").decode().split("\n")
        self.assertEqual(lines[0], "#!/bin/sh")
        self.assertTrue(lines[3].startswith("# Icon: data:image/png;base64,iVBORw0KGgo"))
        self.assertFalse(any("@ICON@" in line or "\r" in line for line in lines))

    def test_full_install(self):
        package.build(self.out, ffmpeg=self.ffmpeg, book_data=[self.data], gain=self.ffmpeg)
        self.assertEqual(self.entries()["co-reader/bin/pcmgain-armhf"], 0o755)
        names = self.entries()
        self.assertEqual(names["co-reader/bin/ffmpeg-armhf"], 0o755)
        for ext in ("words.txt", "words.bin", "report.txt"):
            self.assertIn("koreader/settings/coreader/My Book." + ext, names)

    def test_book_data_needs_both_word_files(self):
        os.remove(os.path.join(self.data, "My Book.words.bin"))
        with self.assertRaises(SystemExit):
            package.build(self.out, book_data=[self.data])

    def test_book_data_dir_without_books(self):
        empty = os.path.join(self.tmp, "empty")
        os.makedirs(empty)
        with self.assertRaises(SystemExit):
            package.build(self.out, book_data=[empty])


if __name__ == "__main__":
    unittest.main()
