"""Tests for tools/from_storyteller.py, and for coreader-build with Storyteller's aligner."""
import os
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import build_sync  # noqa: E402
import from_storyteller as fs  # noqa: E402

CONTAINER = ('<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
             '<rootfile full-path="OPS/c.opf"/></rootfiles></container>')


def par(fragment, begin, end, audio="a-2.wav", page="one.xhtml", kind="storyteller:matched"):
    return ('<par epub:type="%s"><text src="../text/%s#%s"/><audio src="../Audio/%s" clipBegin="%s" '
            'clipEnd="%s"/></par>' % (kind, page, fragment, audio, begin, end))


def smil(*pars):
    return ('<smil xmlns="http://www.w3.org/ns/SMIL" xmlns:epub="http://www.idpf.org/2007/ops"><body><seq>'
            + "".join(pars) + "</seq></body></smil>")


def epub(path, pages, overlays=None, audio=()):
    """pages: {file: body}, overlays: {file: smil}, audio: [(name, bytes)]"""
    overlays = overlays or {}
    items, spine = [], []
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("META-INF/container.xml", CONTAINER)
        for i, (name, body) in enumerate(pages.items()):
            z.writestr("OPS/text/" + name, "<html><head><title>T</title></head><body>%s</body></html>" % body)
            over = ""
            if name in overlays:
                over = ' media-overlay="m%d"' % i
                z.writestr("OPS/smil/%d.smil" % i, overlays[name])
                items.append('<item id="m%d" href="smil/%d.smil" media-type="application/smil+xml"/>' % (i, i))
            items.append('<item id="p%d" href="text/%s" media-type="application/xhtml+xml"%s/>' % (i, name, over))
            spine.append('<itemref idref="p%d"/>' % i)
        for i, (name, data) in enumerate(audio):
            z.writestr("OPS/Audio/" + name, data)
            items.append('<item id="a%d" href="Audio/%s" media-type="audio/wav"/>' % (i, name))
        z.writestr("OPS/c.opf", '<package xmlns="http://www.idpf.org/2007/opf"><manifest>%s</manifest>'
                                '<spine>%s</spine></package>' % ("".join(items), "".join(spine)))
    return path


def wav(seconds):
    """So many seconds of silence, 8 kHz, 8 bit."""
    n = int(seconds * 8000)
    return (b"RIFF" + struct.pack("<I", 36 + n) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 8000, 8000, 1, 8)
            + b"data" + struct.pack("<I", n) + b"\x80" * n)


class Small(unittest.TestCase):
    def test_seconds(self):
        for text, want in (("12.5s", 12.5), ("300ms", 0.3), ("2min", 120), ("1h", 3600), ("7", 7),
                           ("01:02:03.5", 3723.5), ("02:03", 123)):
            self.assertAlmostEqual(fs.seconds(text), want)
        with self.assertRaises(ValueError):
            fs.seconds("soon")

    def test_natural_order(self):
        names = ["00010-00001.mp4", "00002-00011.mp4", "00002-00002.mp4"]
        self.assertEqual(sorted(names, key=fs.natural), [names[2], names[1], names[0]])

    def test_links(self):
        self.assertEqual(fs.join("OPS/smil/1.smil", "../text/a%20b.xhtml#s1"), ("OPS/text/a b.xhtml", "s1"))

    def test_in_order(self):
        self.assertEqual(fs.in_order([1, 2, None, 90, 3, 4, 4]), [1, 2, None, None, 3, 4, 4])
        self.assertEqual(fs.in_order([50, 51, 1, 2, 3]), [None, None, 1, 2, 3])
        self.assertEqual(fs.in_order([None]), [None])

    def test_settle(self):
        self.assertEqual(fs.settle([None, 5, None, 7, None]), [5, 5, 5, 7, 7])
        self.assertEqual(fs.settle([None]), [0.0])

    def test_pieces(self):
        self.assertEqual(fs.starts([10, 20, 5]), [0, 10, 30])
        self.assertAlmostEqual(fs.starts([100, 100], 201)[1], 100.5)        # what the cuts lost, shared out
        with self.assertRaises(fs.NotReadAlong):
            fs.starts([100, 100], 150)


class Marks(unittest.TestCase):
    def words(self, body, *ids):
        return fs.marked_words(("<body>%s</body>" % body).encode(), {name: n for n, name in enumerate(ids)})

    def test_a_mark_goes_to_the_first_word_of_its_sentence(self):
        self.assertEqual(
            self.words('<p>\u201c<span id="a">Go,</span>\u201d he said. <i id="b">\u2014 She</i> went.</p>', "a", "b"),
            [("\u201cGo,\u201d", 0), ("he", None), ("said.", None), ("She", 1), ("went.", None)])

    def test_sentences_without_a_space_between(self):
        self.assertEqual(self.words('<p><b id="a">He</b> left\u2014<b id="b">Then</b> rain.</p>', "a", "b"),
                         [("He", 0), ("left\u2014Then", None), ("rain.", 1)])

    def test_words_joined_by_a_hyphen(self):
        self.assertEqual(self.words('<p><b id="a">Rabbit</b>-<b id="b">Hole</b></p>', "a", "b"),
                         [("Rabbit-Hole", 0)])

    def test_same_words_as_the_plain_book(self):
        body = ('<h1>I</h1><p id="a">One two\n\tthree.</p><p>x</p><div><span id="b">Four</span> \u2013 five<br/>'
                'six</div><style>p{}</style>')
        with tempfile.TemporaryDirectory() as d:
            plain = build_sync.book_words(build_sync.epub_paragraphs(epub(os.path.join(d, "b.epub"), {"1.xhtml": body})))
        self.assertEqual([w for w, _n in self.words(body, "a", "b")], plain)
        self.assertEqual(plain, "One two three. Four five six".split())


class Books(unittest.TestCase):
    PAGES = {"zero.xhtml": '<p id="z0">Printed in a town.</p>',
             "one.xhtml": '<p><span id="s0">One two three.</span> <span id="s1">Four five.</span></p>',
             "two.xhtml": '<p><span id="s0">Six seven.</span> <span id="s1">Eight.</span></p>'}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = self.tmp.name

    def path(self, name):
        return os.path.join(self.dir, name)

    def book(self, **more):
        overlays = {
            "zero.xhtml": smil(par("z0", "0s", "3s", page="zero.xhtml", kind="storyteller:unmatched")),
            "one.xhtml": smil(par("s0", "0s", "1s", kind="storyteller:audio-only"), par("s0", "4.000s", "7.000s"),
                              # said across the end of the first piece
                              par("s1", "9s", "10s"), par("s1", "0s", "1.5s", audio="a-10.wav")),
            "two.xhtml": smil(par("s0", "2s", "4s", "a-10.wav", "two.xhtml"),
                              par("s1", "5s", "6s", "a-10.wav", "two.xhtml"))}
        overlays.update(more)
        return epub(self.path("al.epub"), self.PAGES, overlays, [("a-10.wav", wav(8)), ("a-2.wav", wav(10))])

    def test_one_time_line_for_all_pieces(self):
        words, times = fs.read_along(self.book())
        self.assertEqual(words, "Printed in a town. One two three. Four five. Six seven. Eight.".split())
        got = dict(zip(words, times))
        self.assertIsNone(got["Printed"])                   # nobody read that
        self.assertEqual((got["One"], got["Four"]), (4.0, 9.0))
        self.assertTrue(4 < got["two"] < got["three."] < 7 and 9 < got["five."] < 11.5)
        self.assertEqual((got["Six"], got["Eight."]), (12.0, 15.0))

    def test_files(self):
        plain = epub(self.path("My Book.epub"), {k: v.replace(' id="s0"', "") for k, v in self.PAGES.items()})
        out = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "from_storyteller.py"), self.book(), plain],
                             capture_output=True, text=True)
        self.assertEqual((out.returncode, out.stderr), (0, ""))
        with open(self.path("My Book.words.txt"), encoding="utf-8") as f:
            words = f.read().split("\n")[:-1]
        self.assertEqual(words, build_sync.book_words(build_sync.epub_paragraphs(plain)))
        with open(self.path("My Book.words.bin"), "rb") as f:
            times = struct.unpack("<%dI" % len(words), f.read())
        self.assertEqual(list(times), sorted(times))
        self.assertEqual(times[0], 4000)                    # what comes before the first sentence waits there
        self.assertEqual(times[words.index("Six")], 12000)

    def test_a_plain_book_that_differs_a_little(self):
        plain = epub(self.path("p.epub"), {"1.xhtml": "<p>New words here. One two three. Four 5. Six seven. Eight.</p>"})
        _base, count, share = fs.convert(self.book(), plain)
        self.assertEqual(count, 11)
        self.assertGreater(share, 0.5)
        with open(self.path("p.words.bin"), "rb") as f:
            times = struct.unpack("<11I", f.read())
        self.assertEqual((times[3], times[8]), (4000, 12000))

    def test_refuses(self):
        plain = epub(self.path("p.epub"), {"1.xhtml": "<p>One two three.</p>"})
        other = epub(self.path("o.epub"), {"1.xhtml": "<p>%s</p>" % " ".join("w%d" % i for i in range(40))})
        with open(self.path("short.wav"), "wb") as f:
            f.write(wav(5))
        for args, why in (((plain, plain), "no narration"), ((self.book(), other), "same edition"),
                          ((self.book(), plain, self.path("short.wav")), "not the same recording")):
            with self.assertRaisesRegex(fs.NotReadAlong, why):
                fs.convert(*args)
        self.assertFalse(os.path.exists(self.path("o.words.txt")))

    def test_coreader_build_with_stalign(self):
        """A stand-in for stalign copies a finished book to where the real one writes."""
        plain = epub(self.path("My Book.epub"), {k: v for k, v in self.PAGES.items()})
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono", "-t", "18",
                        self.path("My Book.m4a")], check=True)
        os.mkdir(self.path("bin"))
        stub = self.path("bin/stalign")
        with open(stub, "w") as f:
            f.write('#!/bin/sh\necho "$@" > "%s"\nwhile [ $# -gt 0 ]; do case $1 in --output) out=$2;; '
                    '--audiobook) ls "$2" >> "%s";; esac; shift; done\n[ -z "$FAIL" ] || exit 3\ncp "%s" "$out"\n'
                    % (self.path("args"), self.path("args"), self.book()))
        os.chmod(stub, 0o755)
        env = dict(os.environ, PATH=self.path("bin") + os.pathsep + os.environ["PATH"],
                   XDG_CACHE_HOME=self.path("cache"), HOME=self.dir)
        run = [sys.executable, os.path.join(ROOT, "tools", "build_sync.py"), plain, "--lang", "de"]
        out = subprocess.run(run, capture_output=True, text=True, env=env)
        self.assertEqual(out.returncode, 0, out.stderr)
        with open(self.path("args")) as f:
            args = f.read()
        self.assertIn("--model quartznet15x5 --language de --granularity word", args)
        self.assertIn("p000.m4a", args)
        self.assertTrue(os.path.exists(self.path("My Book.words.bin")))
        cache = "Library/Caches/coreader" if sys.platform == "darwin" else "cache/coreader"
        self.assertEqual(os.listdir(self.path(cache)), [])      # the big files are gone
        out = subprocess.run(run, capture_output=True, text=True, env=dict(env, FAIL="1"))
        self.assertEqual(out.returncode, 1)
        self.assertIn("stopped with 3", out.stderr)
        self.assertNotIn("Traceback", out.stderr)

    def test_pieces_of_the_audiobook(self):
        audio, folder = self.path("a.m4b"), self.path("w/audio")
        os.mkdir(self.path("w"))
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono", "-t", "25",
                        "-f", "mp4", audio], check=True)
        build_sync.pieces(audio, folder, 10)
        names = sorted(os.listdir(folder))
        self.assertEqual(names, ["p000.m4a", "p001.m4a", "p002.m4a"])
        long = [build_sync.audio_duration(os.path.join(folder, n)) for n in names]
        self.assertAlmostEqual(sum(long), build_sync.audio_duration(audio), delta=0.2)
        self.assertAlmostEqual(long[0], 10, delta=0.1)
        with open(os.path.join(folder, "p000.m4a"), "w"):
            pass
        build_sync.pieces(audio, folder, 10)            # there already: left alone
        self.assertEqual(os.path.getsize(os.path.join(folder, "p000.m4a")), 0)
        os.utime(audio, (1, 1))                         # another audiobook of that name
        build_sync.pieces(audio, folder, 10)
        self.assertGreater(os.path.getsize(os.path.join(folder, "p000.m4a")), 0)

    def test_the_model_follows_the_language(self):
        self.assertEqual(build_sync.storyteller_model("en-GB"), "quartznet15x5")
        self.assertEqual(build_sync.storyteller_model("nl"), "mms")


if __name__ == "__main__":
    unittest.main()
