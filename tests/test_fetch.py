"""coreader_fetch.sh against stand-ins for the sites: what comes, what is refused, and who gets the password."""
import os
import subprocess
import tempfile
import unittest

import fake_books

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "plugin", "coreader.koplugin", "coreader_fetch.sh")
SH = ["busybox", "ash"] if subprocess.run(["which", "busybox"], capture_output=True).returncode == 0 else ["sh"]


class Fetch(unittest.TestCase):
    def setUp(self):
        self.server = fake_books.start()
        self.at = "http://127.0.0.1:%d" % self.server.server_address[1]
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.conf = os.path.join(self.dir, "library.txt")
        fake_books.Site.asked.clear()
        self.library('pa"ss w\\ord')

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def library(self, password):
        with open(self.conf, "w") as f:
            f.write("server = %s\nname = reader\npassword = %s\n" % (self.at, password))

    def run_script(self, *args, open_test=True):
        out = os.path.join(self.dir, "out")
        if os.path.exists(out):
            os.remove(out)
        env = dict(os.environ, LIB_CONF=self.conf, CA_FILE="/none", no_proxy="127.0.0.1", NO_PROXY="127.0.0.1")
        env.pop("OPEN_TEST", None)
        if open_test:
            env["OPEN_TEST"] = self.at + "/g"
        subprocess.run(SH + [SCRIPT] + [a.replace("OUT", out) for a in args], env=env, check=False, timeout=60)
        if not os.path.exists(out):
            return None, ""
        with open(out, "rb") as f:
            first, _, rest = f.read().partition(b"\n")
        return first.decode(), rest.decode("utf-8", "replace")

    def test_a_page(self):
        word, body = self.run_script("page", self.at + "/g/ebooks/search.opds/?query=time", "OUT")
        self.assertEqual(word, "ok")
        self.assertIn("The Time Machine", body)

    def test_a_book_through_a_redirect(self):
        dest = os.path.join(self.dir, "A Book - It's one.epub")
        self.assertEqual(self.run_script("book", self.at + "/g/ebooks/35.epub3.images", dest, "OUT")[0], "ok")
        with open(dest, "rb") as f:
            self.assertEqual(f.read(), fake_books.epub("The Time Machine", "H. G. Wells", 400000))
        self.assertEqual([n for n in os.listdir(self.dir) if n.endswith(".part")], [])

    def test_nothing_is_written_over(self):
        dest = os.path.join(self.dir, "a.epub")
        with open(dest, "w") as f:
            f.write("mine")
        self.assertEqual(self.run_script("book", self.at + "/g/ebooks/35.epub3.images", dest, "OUT")[0], "exists")
        with open(dest) as f:
            self.assertEqual(f.read(), "mine")

    def test_what_is_no_book_is_not_kept(self):
        for number in (345, 55):    # a message instead of a book; half a book
            dest = os.path.join(self.dir, "%d.epub" % number)
            self.assertEqual(self.run_script("book", self.at + "/g/ebooks/%d.epub3.images" % number, dest, "OUT")[0], "notabook")
            self.assertEqual([n for n in os.listdir(self.dir) if n.startswith(str(number))], [])

    def test_not_there(self):
        self.assertEqual(self.run_script("page", self.at + "/g/ebooks/999.opds", "OUT")[0], "none")

    def test_own_library(self):
        word, body = self.run_script("page", self.at + "/opds/new", "OUT", open_test=False)
        self.assertEqual(word, "ok")
        self.assertIn("Project Dawn", body)
        self.library("wrong")
        self.assertEqual(self.run_script("page", self.at + "/opds/new", "OUT", open_test=False)[0], "denied")

    def test_the_password_goes_to_the_own_library_only(self):
        self.run_script("page", self.at + "/g/ebooks/search.opds/?query=time", "OUT")
        self.assertEqual([a for _p, a in fake_books.Site.asked], [None])

    def test_other_places_are_not_asked(self):
        for url in ("http://www.gutenberg.org/x", "https://example.org/a.epub", "https://www.gutenberg.org.evil.example/x", "file:///etc/passwd",
                    self.at + "0/opds", "-o/tmp/x", "https://archive.org/a b", 'https://archive.org/"x'):
            self.assertEqual(self.run_script("page", url, "OUT", open_test=False)[0], "setup", url)
        self.assertEqual(fake_books.Site.asked, [])

    def test_offline(self):
        with open(self.conf, "w") as f:
            f.write("server = http://127.0.0.1:9\n")
        self.assertEqual(self.run_script("page", "http://127.0.0.1:9/opds", "OUT", open_test=False)[0], "offline")

    def test_covers(self):
        todo = os.path.join(self.dir, "list")
        a, b, c = (os.path.join(self.dir, n) for n in ("a.jpg", "b.jpg", "c.jpg"))
        with open(todo, "w") as f:
            f.write("%s/g/cache/epub/35/pg35.cover.medium.jpg %s\nhttps://example.org/x.jpg %s\n%s/g/none.jpg.opds %s\n" % (self.at, a, b, self.at, c))
        self.run_script("covers", todo)
        self.assertTrue(os.path.getsize(a) > 3)
        self.assertFalse(os.path.exists(b))
        self.assertFalse(os.path.exists(todo))


if __name__ == "__main__":
    unittest.main()
