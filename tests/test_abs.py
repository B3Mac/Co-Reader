"""Tests for coreader_abs.sh against a small server. Run from the repository root; needs curl."""
import http.server
import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest

SCRIPT = "plugin/coreader.koplugin/coreader_abs.sh"
SH = os.environ.get("TEST_SH", "sh").split()
KEY = "eyJhbGciOiJIUzI1NiJ9.eyJrIjoxfQ.a-b_c"
SECRET = 'a "b\\ c\\n%s$(id)`x` \u00e9\'#=\t'
ITEM = "1b6c1f3e-0000-4000-8000-0123456789ab"


class Server(http.server.BaseHTTPRequestHandler):
    progress = None
    seen = []
    before_patch = None
    reply = None

    def log_message(self, *a): pass

    def answer(self, code, body=b"", head=()):
        self.send_response(code)
        for k, v in head: self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_one(self):
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n)
        Server.seen.append((self.command, self.path, data.decode()))
        if Server.reply: return self.answer(*Server.reply)
        if self.path == "/login" and self.command == "POST":
            Server.seen[-1] += (self.headers.get("Authorization"), self.headers.get("Content-Type"))
            return self.answer(200 if json.loads(data)["password"] == SECRET else 401, b'{"user":{}}')
        if self.headers.get("Authorization") != "Bearer " + KEY: return self.answer(401)
        if self.path == "/api/me/progress/" + ITEM:
            if self.command == "GET":
                if Server.progress is None: return self.answer(404)
                return self.answer(200, json.dumps(Server.progress).encode())
            if self.command == "PATCH":
                Server.progress = dict(Server.progress or {}, **json.loads(data))
                return self.answer(200, b"OK")
        if self.path.startswith("/api/libraries"): return self.answer(200, b'{"libraries":[]}\n')
        self.answer(404)
    do_GET = do_PATCH = do_POST = handle_one


@unittest.skipUnless(shutil.which("curl"), "needs curl")
class Abs(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
        cls.url = "http://127.0.0.1:%d" % cls.httpd.server_address[1]
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown(); cls.httpd.server_close()

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.conf()
        Server.progress, Server.seen, Server.reply = None, [], None

    def tearDown(self): shutil.rmtree(self.tmp)

    def conf(self, text=None):
        with open(self.tmp + "/conf", "wb") as f:
            f.write((text or "server = %s\nkey = %s\n" % (self.url, KEY)).encode())

    def run_(self, *args, path=None):
        out = self.tmp + "/out"
        env = dict(os.environ, BASE=self.tmp + "/base", ABS_CONF=self.tmp + "/conf", CA_FILE="/nonexistent")
        for v in ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"): env.pop(v, None)
        if path: env["PATH"] = path + ":" + env["PATH"]
        subprocess.run(SH + [SCRIPT] + list(args) + [out], env=env, check=True, timeout=60)
        with open(out) as f: text = f.read()
        os.remove(out)
        self.assertEqual(os.listdir(self.tmp + "/base"), [])
        self.assertEqual(sorted(x for x in os.listdir(self.tmp) if x.startswith("out")), [], "nothing left behind")
        return text

    def push(self, base, pos, dur="75000.000"): return self.run_("push", ITEM, base, pos, dur)
    def patches(self): return [json.loads(d) for m, _p, d in Server.seen if m == "PATCH"]

    def test_get(self):
        self.assertEqual(self.run_("get", "/api/libraries"), 'ok\n{"libraries":[]}\n')
        self.assertEqual(self.run_("get", "/api/me/progress/" + ITEM), "none\n")
        Server.progress = {"currentTime": 12.5}
        self.assertEqual(self.run_("get", "/api/me/progress/" + ITEM), 'ok\n{"currentTime": 12.5}')

    def test_first_save(self):
        self.assertEqual(self.push("-", "7500.000"), "ok\n")
        self.assertEqual(self.patches(), [{"currentTime": 7500, "duration": 75000, "progress": 0.1}])

    def test_save_after_base(self):
        Server.progress = {"id": "x", "currentTime": 500.123456, "isFinished": False}
        self.assertEqual(self.push("500.123", "700.000"), "ok\n")
        self.assertEqual(Server.progress["currentTime"], 700)

    def test_never_over_somebody_else(self):
        Server.progress = {"currentTime": 900.5, "ebookProgress": 0.4}
        for base in ("500.000", "-", "500.000,600.000"):
            self.assertEqual(self.push(base, "700.000"), "moved 900.500\n")
        self.assertEqual(self.patches(), [])

    def test_several_bases(self):
        Server.progress = {"currentTime": 600}
        self.assertEqual(self.push("500.000,600.000,640.000", "700.000"), "ok\n")

    def test_already_there(self):
        Server.progress = {"currentTime": 700.4}
        self.assertEqual(self.push("500.000", "700.000"), "ok\n")
        self.assertEqual(self.patches(), [])

    def test_ebook_only_record(self):
        Server.progress = {"currentTime": 0, "ebookProgress": 0.4}
        self.assertEqual(self.push("-", "700.000"), "ok\n")

    def test_big_and_odd_numbers(self):
        Server.progress = {"currentTime": 1.899340123e5}
        self.assertEqual(self.push("189934.012", "189940.000", "189941.500"), "ok\n")
        Server.progress = {"currentTime": 3}
        self.assertEqual(self.push("3.000", "50.000", "0.000"), "ok\n")
        self.assertEqual(self.patches()[-1], {"currentTime": 50})

    def test_wrong_key(self):
        self.conf("server = %s\nkey = nope\n" % self.url)
        self.assertEqual(self.run_("get", "/api/libraries"), "denied\n")
        self.assertEqual(self.push("-", "5.000"), "denied\n")

    def test_offline(self):
        s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
        self.conf("server = http://127.0.0.1:%d\nkey = %s\n" % (port, KEY))
        self.assertEqual(self.run_("get", "/api/libraries"), "offline\n")
        self.assertEqual(self.push("-", "5.000"), "offline\n")

    def test_not_tls(self):
        self.conf("server = %s\nkey = %s\n" % (self.url.replace("http", "https"), KEY))
        self.assertEqual(self.run_("get", "/api/libraries"), "tls\n")

    def test_server_trouble(self):
        Server.reply = (500,)
        self.assertEqual(self.run_("get", "/api/libraries"), "error http 500\n")
        self.assertEqual(self.push("-", "5.000"), "error http 500\n")

    def test_redirect_is_not_followed(self):
        Server.reply = (302, b"", [("Location", self.url + "/elsewhere")])
        self.assertEqual(self.run_("get", "/api/libraries"), "error http 302\n")
        self.assertEqual(len(Server.seen), 1)

    def test_setup_file(self):
        for text in (
            "server = %s/\r\nkey = %s\r\n" % (self.url, KEY),
            "\ufeffserver=%s\nkey=%s" % (self.url, KEY),
            "  server =  %s  \n\n  key = %s  \n" % (self.url, KEY),
        ):
            self.conf(text)
            self.assertTrue(self.run_("get", "/api/libraries").startswith("ok\n"), repr(text))
        for text in ("server = %s\n" % self.url, "key = %s\n" % KEY, "server = ftp://x\nkey = %s\n" % KEY,
                     "server = http://x$(touch /tmp/no)\nkey = a\n", 'server = %s\nkey = a"b\n' % self.url, " "):
            self.conf(text)
            self.assertEqual(self.run_("get", "/api/libraries"), "setup\n", repr(text))

    def test_bad_arguments_send_nothing(self):
        self.assertEqual(self.run_("push", "../users", "-", "5.000", "9.000"), "error item\n")
        self.assertEqual(self.run_("push", ITEM, "-", "5;x", "9.000"), "error number\n")
        self.assertEqual(self.run_("push", ITEM, "a", "5.0", "9.000"), "error number\n")
        self.assertEqual(Server.seen, [])

    def post(self, server, where, key, tbl, path=None):
        out = self.tmp + "/out"
        env = dict(os.environ, BASE=self.tmp + "/base", ABS_CONF="/nonexistent", CA_FILE="/nonexistent")
        for v in ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"): env.pop(v, None)
        if path: env["PATH"] = path + ":" + env["PATH"]
        subprocess.run(SH + [SCRIPT, "post", server, where, out], env=env, check=True, timeout=5,
                       input=(key + "\n" + json.dumps(tbl, ensure_ascii=False) + "\n").encode())
        for _ in range(300):
            if os.path.exists(out): break
            time.sleep(0.02)
        with open(out) as f: text = f.read()
        self.assertEqual(os.stat(out).st_mode & 0o77, 0, "for nobody else to read")
        os.remove(out); time.sleep(0.05)
        self.assertEqual(sorted(x for x in os.listdir(self.tmp) if x.startswith("out")), [], "nothing left behind")
        return text

    def test_sign_in(self):
        b = self.tmp + "/base2"; os.mkdir(b)
        with open(b + "/curl", "w") as f:
            f.write('#!/bin/sh\nprintf "%%s\\n" "$@" >> "%s/args"\nexec %s "$@"\n' % (b, shutil.which("curl")))
        os.chmod(b + "/curl", 0o755)
        me = {"username": "me", "password": SECRET}
        self.assertEqual(self.post(self.url + "/", "/login", "", me, path=b), 'ok\n{"user":{}}')
        self.assertEqual(json.loads(Server.seen[0][2]), me)
        self.assertEqual(Server.seen[0][3:], (None, "application/json"))
        with open(b + "/args") as f: args = f.read()
        self.assertIn("/login", args)
        self.assertNotIn("password", args)
        self.assertEqual(self.post(self.url, "/login", "", {"username": "me", "password": "no"}), "denied\n")
        self.assertEqual(self.post(self.url, "/api/nothing", KEY, {"a": 1}), "none\n")
        self.assertEqual(self.post("ftp://x", "/login", "", me), "setup\n")
        s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
        self.assertEqual(self.post("http://127.0.0.1:%d" % port, "/login", "", me), "offline\n")

    def test_key_is_on_no_command_line(self):
        """a curl that writes down its arguments"""
        b = self.tmp + "/base2"; os.mkdir(b)
        with open(b + "/curl", "w") as f:
            f.write('#!/bin/sh\nprintf "%%s\\n" "$@" >> "%s/args"\nexec %s "$@"\n' % (b, shutil.which("curl")))
        os.chmod(b + "/curl", 0o755)
        Server.progress = {"currentTime": 5}
        self.assertEqual(self.run_("push", ITEM, "5.000", "50.000", "9.0", path=b), "ok\n")
        with open(b + "/args") as f: args = f.read()
        self.assertIn("/api/me/progress/", args)
        self.assertNotIn(KEY, args)


if __name__ == "__main__":
    unittest.main()
