"""Tests for coreader_get.sh and m4bcut against a small server. Run from the repository root; needs curl and ffmpeg."""
import http.server
import os
import re
import shutil
import signal
import subprocess
import tempfile
import threading
import time
import unittest

SCRIPT = os.path.abspath("plugin/coreader.koplugin/coreader_get.sh")
CUT = os.path.abspath("cut/m4bcut-host")
SH = os.environ.get("TEST_SH", "sh").split()
ITEM = "1b6c1f3e-0000-4000-8000-0123456789ab"
KEY = "key.of-the_test"


def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *args], check=True)


def sound(*args):
    whole = ["-ignore_editlist", "1"] if args[-1].endswith(".m4b") else []  # parts have none
    return subprocess.run(["ffmpeg", "-v", "error", *whole, *args, "-f", "s16le", "-"],
                          check=True, capture_output=True).stdout


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def reset(self):
        self.files, self.asked, self.code, self.cut_after, self.slow = {}, [], None, None, 0


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def do_GET(self):
        s = self.server
        s.asked.append((self.path, self.headers.get("Range")))
        if self.headers.get("Authorization") != "Bearer " + KEY or s.code:
            return self.send_error(s.code or 401)
        m = re.fullmatch(r"/api/items/%s/file/(\w+)/download" % ITEM, self.path)
        if not m or m[1] not in s.files: return self.send_error(404)
        data = s.files[m[1]]
        a, b = re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers["Range"]).groups()
        body = data[int(a):int(b) + 1]
        self.send_response(206)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Range", "bytes %s-%d/%d" % (a, int(a) + len(body) - 1, len(data)))
        self.end_headers()
        if s.cut_after is not None and len(body) > s.cut_after:
            self.wfile.write(body[:s.cut_after]); s.cut_after = None
            self.connection.close(); return
        for i in range(0, len(body), 20000):
            self.wfile.write(body[i:i + 20000])
            if s.slow: time.sleep(s.slow)


@unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("curl"), "needs ffmpeg and curl")
class Get(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.made = tempfile.TemporaryDirectory(); d = cls.made.name
        # sound that is different everywhere, a cover and chapters as audiobooks have them
        ffmpeg("-f", "lavfi", "-i", "aevalsrc='0.4*sin(2*PI*(200+3*t)*t)+0.1*random(0)':s=44100:d=200", "-c:a", "aac", "-b:a", "64k", d + "/plain.m4b")
        ffmpeg("-f", "lavfi", "-i", "testsrc=s=64x64:d=1:r=1", "-frames:v", "1", d + "/cover.jpg")
        with open(d + "/meta", "w") as f:
            f.write(";FFMETADATA1\n" + "".join("[CHAPTER]\nTIMEBASE=1/1\nSTART=%d\nEND=%d\ntitle=C%d\n" % (i * 50, i * 50 + 50, i) for i in range(4)))
        ffmpeg("-i", d + "/plain.m4b", "-i", d + "/cover.jpg", "-i", d + "/meta", "-map", "0:a", "-map", "1:v", "-map_metadata", "2",
               "-c", "copy", "-disposition:v", "attached_pic", "-movflags", "+faststart", d + "/book.m4b")
        for i in range(3):
            ffmpeg("-f", "lavfi", "-i", "sine=%d:d=20" % (300 + i * 100), "-b:a", "64k", d + "/%d.mp3" % i)
        cls.server = Server(("127.0.0.1", 0), Handler); cls.server.reset()
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown(); cls.server.server_close(); cls.made.cleanup()

    def setUp(self):
        t = tempfile.TemporaryDirectory(); self.addCleanup(t.cleanup)
        self.root = t.name; self.server.reset()
        with open(self.root + "/conf", "w") as f:
            f.write("server = http://127.0.0.1:%d\nkey = %s\n" % (self.server.server_address[1], KEY))
        self.dir = self.root + "/audiobooks/It's a Book"; os.makedirs(self.dir)
        self.env = dict(os.environ, ROOT=self.root, BASE=self.root + "/tmp", ABS_CONF=self.root + "/conf", CUT_PATH=CUT, STAGE=self.root + "/stage",
                        CA_FILE="/none", PART_SECONDS="60", CUT_FROM="100", SPARE_KB="0", RETRY="0.2", no_proxy="*")

    def made_file(self, name):
        with open(self.made.name + "/" + name, "rb") as f: return f.read()

    def job(self, *lines, at=0):
        with open(self.dir + "/download.txt", "w") as f:
            f.write("item %s\nname It's a Book\nat %s\n" % (ITEM, at) + "".join(l + "\n" for l in lines))

    def audio(self, ino, name, seconds):
        self.server.files[ino] = self.made_file(name)
        return "audio %s %d %s %s" % (ino, len(self.server.files[ino]), seconds, name.split(".")[1])

    def start(self, *owner): return subprocess.Popen([*SH, SCRIPT, "run", self.dir + "/download.txt", *owner], env=self.env)

    def run_job(self): self.start().wait(timeout=60); return self.state()

    def state(self):
        with open(self.root + "/tmp/get/state") as f: return dict(l.rstrip("\n").split("=", 1) for l in f)

    def wait(self, what, seconds=20):
        end = time.time() + seconds
        while time.time() < end:
            try:
                if what(): return
            except OSError: pass
            time.sleep(0.05)
        self.fail("waited in vain; " + repr(self.state()))

    def list(self): return self.dir + "/It's a Book.ffconcat"

    def same_sound(self, name):
        self.assertEqual(sound("-f", "concat", "-i", self.list()), sound("-i", self.made.name + "/" + name))

    def test_cut_while_it_comes(self):
        for name in ("plain.m4b", "book.m4b"):  # contents at the end, and at the beginning
            with self.subTest(name):
                self.setUp()
                self.job(self.audio("7", name, 200))
                state = self.run_job()
                self.assertEqual((state["phase"], state["why"], state["done"]), ("done", "", state["total"]))
                self.assertEqual(sorted(os.listdir(self.dir)), ["It's a Book.ffconcat", "from-audiobookshelf.txt", "p000.m4a", "p001.m4a", "p002.m4a", "p003.m4a"])
                self.same_sound(name)
                with open(self.list()) as f: long = sum(float(l.split()[1]) for l in f if l.startswith("duration"))
                self.assertAlmostEqual(long, 200, delta=0.1)

    def test_the_part_being_listened_to_comes_early(self):
        self.job(self.audio("7", "plain.m4b", 200), at=130)
        self.server.slow = 0.05
        p = self.start(); order = []
        while p.poll() is None:
            for n in sorted(os.listdir(self.dir)):
                if re.fullmatch(r"p\d+\.m4a", n) and n not in order: order.append(n)
            time.sleep(0.01)
        self.assertEqual(order, ["p000.m4a", "p002.m4a", "p003.m4a", "p001.m4a"])

    def test_book_and_timing(self):
        self.server.files.update(e=b"the epub", t=b"word\n", b=b"\1\0\0\0")
        self.job("epub e 8", "words txt t 5", "words bin b 4")
        self.assertEqual(self.run_job()["phase"], "done")
        for path, want in (("/Books/It's a Book.epub", b"the epub"), ("/koreader/settings/coreader/It's a Book.words.txt", b"word\n"),
                           ("/koreader/settings/coreader/It's a Book.words.bin", b"\1\0\0\0")):
            with open(self.root + path, "rb") as f: self.assertEqual(f.read(), want)

    def test_a_book_that_is_there_stays(self):
        os.makedirs(self.root + "/Books")
        with open(self.root + "/Books/It's a Book.epub", "w") as f: f.write("mine")
        self.server.files["e"] = b"the epub"; self.job("epub e 8")
        self.assertEqual(self.run_job()["phase"], "done")
        with open(self.root + "/Books/It's a Book.epub") as f: self.assertEqual(f.read(), "mine")

    def test_many_files(self):
        self.job(*(self.audio(str(i), "%d.mp3" % i, 20.0) for i in range(3)))
        self.assertEqual(self.run_job()["phase"], "done")
        for i in range(3):
            with open(self.dir + "/p00%d.mp3" % i, "rb") as f: self.assertEqual(f.read(), self.made_file("%d.mp3" % i))

    def test_without_the_cutter_it_stays_whole(self):
        self.env["CUT_PATH"] = "/none"; self.job(self.audio("7", "plain.m4b", 200))
        self.assertEqual(self.run_job()["phase"], "done")
        with open(self.dir + "/p000.m4b", "rb") as f: self.assertEqual(f.read(), self.made_file("plain.m4b"))

    def test_the_connection_breaks(self):
        self.job(self.audio("7", "plain.m4b", 200), self.audio("8", "0.mp3", 20))
        self.server.cut_after = 150000
        self.assertEqual(self.run_job()["phase"], "done")
        self.assertEqual(sound("-i", self.dir + "/p004.mp3"), sound("-i", self.made.name + "/0.mp3"))
        ranges = [r for p, r in self.server.asked]
        self.assertEqual(len(ranges) - len(set(ranges)), 1)  # only the broken piece was asked for twice

    def test_stop_and_go_on(self):
        self.job(self.audio("7", "plain.m4b", 200)); self.server.slow = 0.05
        p = self.start(); self.wait(lambda: os.path.exists(self.dir + "/p001.m4a"))
        subprocess.run([*SH, SCRIPT, "stop"], env=self.env); p.wait(timeout=10)
        self.assertEqual(self.state()["phase"], "stopped")
        time.sleep(0.3); left = subprocess.run(["pgrep", "-f", self.root], capture_output=True, text=True).stdout
        self.assertEqual(left, "")
        self.server.slow = 0; asked = len(self.server.asked)
        self.assertEqual(self.run_job()["phase"], "done")
        self.assertLessEqual(len(self.server.asked) - asked, 2)
        self.same_sound("plain.m4b")

    def test_stopping_starts_nothing(self):
        # A Kindle has hundreds of processes, so looking through them takes a while. A search for the
        # children to end that found its own helpers among them went on for ever there.
        crowd = [subprocess.Popen(["sleep", "60"]) for _ in range(400)]
        self.addCleanup(lambda: [(c.kill(), c.wait()) for c in crowd])
        self.job(self.audio("7", "plain.m4b", 200)); self.server.slow = 0.1
        p = self.start(); self.wait(lambda: os.path.exists(self.dir + "/p000.m4a.part"))
        begin = time.time(); p.send_signal(signal.SIGTERM); p.wait(timeout=8)
        self.assertLess(time.time() - begin, 5); self.assertEqual(self.state()["phase"], "stopped")
        time.sleep(0.5); self.assertEqual(subprocess.run(["pgrep", "-f", self.root], capture_output=True, text=True).stdout, "")

    def test_ends_with_its_owner(self):
        self.job(self.audio("7", "plain.m4b", 200)); self.server.slow = 0.4
        owner = subprocess.Popen(["sleep", "100"]); p = self.start(str(owner.pid))
        self.wait(lambda: self.state()["phase"] == "working"); owner.kill(); owner.wait()
        p.wait(timeout=10); self.assertEqual(self.state()["phase"], "stopped")

    def test_only_one_at_a_time(self):
        self.job(self.audio("7", "plain.m4b", 200)); self.server.slow = 0.2
        p = self.start(); self.wait(lambda: self.state()["phase"] == "working")
        self.assertEqual(self.start().wait(timeout=10), 3); p.send_signal(signal.SIGTERM); p.wait(timeout=10)

    def test_says_what_is_wrong(self):
        for code, why in ((403, "denied"), (404, "none"), (400, "error")):
            self.setUp(); self.server.code = code; self.job("epub e 8")
            state = self.run_job(); self.assertEqual((state["phase"], state["why"]), ("error", why))
        self.setUp(); self.env["SPARE_KB"] = "999999999999"; self.job(self.audio("7", "plain.m4b", 200))
        state = self.run_job(); self.assertEqual((state["phase"], state["why"]), ("error", "space")); self.assertEqual(self.server.asked, [])

    def test_waits_for_the_network(self):
        self.job("epub e 8"); self.server.files["e"] = b"the epub"; self.server.code = 503
        p = self.start(); self.wait(lambda: self.state()["phase"] == "waiting"); self.server.code = None
        p.wait(timeout=10); self.assertEqual(self.state()["phase"], "done")

    def test_no_nonsense_in_names(self):
        for line in ("name ../x", "name .x", "item a/b"):
            with open(self.dir + "/download.txt", "w") as f: f.write(line + "\nitem %s\nname N\n" % ITEM)
            self.assertEqual(self.run_job()["why"], "setup")

    def test_cutter_refuses(self):
        with open(self.root + "/x", "wb") as f: f.write(self.made_file("plain.m4b")[:5000])
        self.assertEqual(subprocess.run([CUT, "plan", self.root + "/x", "60"], capture_output=True).returncode, 3)
        for n in range(0, 400, 7):  # a table of contents that is cut off or wrong must never crash it
            data = self.made_file("book.m4b"); at = data.index(b"moov") - 4; size = int.from_bytes(data[at:at + 4], "big")
            moov = bytearray(data[at:at + size]); moov[8 + n * (size - 40) // 400:12 + n * (size - 40) // 400] = b"\xff\xff\xff\xf0"
            with open(self.root + "/m", "wb") as f: f.write(moov)
            self.assertIn(subprocess.run([CUT, "plan", self.root + "/m", "60"], capture_output=True, timeout=20).returncode, (0, 3))


if __name__ == "__main__":
    unittest.main()
