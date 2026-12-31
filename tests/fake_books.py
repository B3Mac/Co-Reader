"""Stands in for Project Gutenberg, the Internet Archive and a Calibre-Web, for tests. Made-up answers in the real form."""
import base64
import http.server
import io
import json
import re
import sys
import threading
import time
import zipfile

BOOKS = [(35, "The Time Machine", "H. G. Wells"), (84, "Frankenstein; or, The modern Prometheus", "Mary Wollstonecraft Shelley"),
         (345, "Dracula", "Bram Stoker"), (55, "The Wonderful Wizard of Oz", "L. Frank Baum"), (36, "The War of the Worlds", "H. G. Wells"),
         (120, "Treasure Island", "Robert Louis Stevenson"), (1661, "The Adventures of Sherlock Holmes", "Arthur Conan Doyle"),
         (2701, "Moby Dick; Or, The Whale", "Herman Melville"), (1342, "Pride &amp; Prejudice", "Jane Austen")]
OWN = [("7", "Project Dawn", "Ann Author"), ("8", "The Time Machine: Annotated", "H. G. Wells")]
LOGIN = "Basic " + base64.b64encode(b"reader:pa\"ss w\\ord").decode()


def epub(title, author="Somebody", size=0):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("c.opf", '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="i"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>%s</dc:title><dc:creator>%s</dc:creator><dc:language>en</dc:language><dc:identifier id="i">x</dc:identifier></metadata><manifest><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="a"/></spine></package>' % (title, author))
        z.writestr("a.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head><body><h1>%s</h1>%s</body></html>' % (title, "<p>It was a bright cold evening.</p>" * 200))
        if size:
            z.writestr("pad.bin", bytes(i * 31 % 251 for i in range(1000)) * (size // 1000))
    return out.getvalue()


def picture(n):
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        return b"\xff\xd8\xff\xd9"
    im = Image.new("L", (200, 300), 40 + n * 37 % 200)
    d = ImageDraw.Draw(im)
    for i in range(1, 9):
        d.ellipse([100 - i * 11, 120 - i * 11, 100 + i * 11, 120 + i * 11], outline=255 if im.getpixel((0, 0)) < 128 else 0, width=2)
    d.text((20, 250), str(n), fill=255 if im.getpixel((0, 0)) < 128 else 0)
    out = io.BytesIO()
    im.save(out, "JPEG")
    return out.getvalue()


def feed(entries):
    return '<?xml version="1.0" encoding="utf-8"?>\n<feed xmlns="http://www.w3.org/2005/Atom">\n<title>Books</title>\n' + "".join("<entry>\n%s\n</entry>\n" % e for e in entries) + "</feed>"


class Site(http.server.BaseHTTPRequestHandler):
    slow = 0        # seconds a book takes
    asked = []      # (path, Authorization)

    def log_message(self, *a):
        pass

    def send(self, body, kind="application/atom+xml", code=200, **headers):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for k, v in headers.items():
            self.send_header(k.replace("_", "-"), v)
        self.end_headers()
        parts = 20 if self.slow and len(body) > 20000 else 1
        try:
            for i in range(parts):
                self.wfile.write(body[len(body) * i // parts:len(body) * (i + 1) // parts])
                if parts > 1:
                    time.sleep(self.slow / parts)
        except OSError:
            pass

    def do_GET(self):
        path = self.path
        Site.asked.append((path, self.headers.get("Authorization")))
        here = "http://%s" % self.headers["Host"]
        if path.startswith("/g/"):
            if path.startswith("/g/ebooks/search.opds/?query=nothing"):
                return self.send(feed([]))
            m = re.match(r"/g/ebooks/(\d+)\.opds", path)
            if m:
                n = int(m.group(1))
                title = dict((b[0], b[1]) for b in BOOKS).get(n)
                if not title:
                    return self.send("no", code=404)
                link = '<link type="application/epub+zip" rel="http://opds-spec.org/acquisition" title="EPUB" length="%d" href="%s/g/ebooks/%d.%s"/>'
                size = len(epub(title, size=400000))
                return self.send(feed(["<title>%s</title><content type=\"xhtml\"><div><p>\nSummary:\n\"%s\" is a story about a &lt;journey&gt; &#8212; and back. (This is an automatically generated summary.)\n</p></div></content><rights>Public domain in the USA.</rights>%s" % (title, title, link % (size, here, n, "epub.noimages")),
                                       "<title>%s</title>%s" % (title, link % (size, here, n, "epub3.images"))]))
            m = re.match(r"/g/ebooks/(\d+)\.epub", path)
            if m:
                return self.send("moved", "text/html", 302, Location="/g/cache/epub/%s/pg.epub" % m.group(1))
            m = re.match(r"/g/cache/epub/(\d+)/pg\.epub", path)
            if m:
                n = int(m.group(1))
                if n == 345:
                    return self.send("<html>Too many requests today</html>", "text/html")
                if n == 55:
                    return self.send(epub("Oz", size=300000)[:200000], "application/epub+zip")
                b = [b for b in BOOKS if b[0] == n][0]
                return self.send(epub(b[1], b[2], 400000), "application/epub+zip")
            m = re.match(r"/g/cache/epub/(\d+)/pg", path)
            if m:
                return self.send(picture(int(m.group(1))), "image/jpeg")
            return self.send(feed(["<id>https://www.gutenberg.org/ebooks/%d.opds</id>\n<title>%s</title>\n<content type=\"text\">%s</content>" % b for b in BOOKS]
                                  + ["<id>https://www.gutenberg.org/ebooks/authors/search.opds/?query=x</id><title>Authors</title>"]))
        if path.startswith("/a/advancedsearch.php"):
            docs = [] if "nothing" in path else [
                {"identifier": "timemachine00well", "title": "The time machine ; an invention", "creator": "Wells, H. G. (Herbert George), 1866-1946", "year": 1922},
                {"identifier": "machinery_of_time", "title": "The Machinery of Time", "creator": ["Smith, John", "Doe, Jane"], "year": "1901"},
                {"identifier": "stolen", "title": "A New Bestseller", "creator": "Somebody", "year": 2019}, {"identifier": "undated", "title": "Undated"}]
            return self.send(json.dumps({"response": {"numFound": len(docs), "docs": docs}}), "application/json")
        if path.startswith("/a/metadata/"):
            return self.send(json.dumps({"metadata": {"description": ["<p>An old book.</p>"]}, "files": [{"name": "x.pdf", "format": "Text PDF"}, {"name": "old book.epub", "format": "EPUB", "size": "51000"}]}), "application/json")
        if path.startswith("/a/download/"):
            return self.send(epub("The Machinery of Time", "John Smith", 50000), "application/epub+zip")
        if path.startswith("/a/services/img/"):
            return self.send(picture(len(path)), "image/jpeg")
        if path.startswith("/opds"):
            if self.headers.get("Authorization") != LOGIN:
                return self.send("Unauthorized Access", "text/html", 401)
            if path.startswith("/opds/download/"):
                b = [b for b in OWN if b[0] == path.split("/")[3]][0]
                return self.send(epub(b[1], b[2]), "application/epub+zip")
            if path.startswith("/opds/cover/"):
                return self.send(picture(9), "image/jpeg")
            hits = [] if "nothing" in path else OWN
            return self.send(feed(['<title>%s</title><author><name>%s</name></author><published>2024-05-01T00:00:00+00:00</published><summary>Mine.</summary><link type="image/jpeg" href="/opds/cover/%s" rel="http://opds-spec.org/image"/><link rel="http://opds-spec.org/acquisition" href="/opds/download/%s/epub/" length="9000" type="application/epub+zip"/>' % (t, a, i, i) for i, t, a in hits]))
        self.send("no", code=404)


def start(port=0):
    s = http.server.ThreadingHTTPServer(("127.0.0.1", port), Site)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s


if __name__ == "__main__":
    Site.slow = float(sys.argv[2]) if len(sys.argv) > 2 else 0
    start(int(sys.argv[1]))
    while True:
        time.sleep(1000)
