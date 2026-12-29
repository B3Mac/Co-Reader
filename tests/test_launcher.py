"""The library tile: the Kindle's status bar is stopped while the app runs, and always comes back."""
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import package  # noqa: E402


class Launcher(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        d = self.dir.name
        for sub in ("koreader", "bin", "upstart", "Books"):
            os.mkdir(os.path.join(d, sub))
        for name in ("stop", "start"):
            self.write("bin/" + name, '#!/bin/sh\necho "%s $*" >> %s/log\n' % (name, d))
        self.write("upstart/statusbar.conf", "respawn\n")
        self.koreader()
        text = package.launcher().decode()
        self.write("tile.sh", text.replace("/mnt/us", d).replace("/etc/upstart", d + "/upstart"))

    def write(self, name, text):
        path = os.path.join(self.dir.name, name)
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, 0o755)

    def koreader(self, extra="", code=0):
        self.write("koreader/koreader.sh", '#!/bin/sh\n%s\necho "koreader $*" >> %s/log\nexit %d\n' % (extra, self.dir.name, code))

    def command(self):
        env = dict(os.environ, PATH=self.dir.name + "/bin:" + os.environ["PATH"])
        return dict(args=["sh", os.path.join(self.dir.name, "tile.sh")], env=env)

    def log(self):
        try:
            with open(os.path.join(self.dir.name, "log")) as f:
                return f.read().replace(self.dir.name, "").splitlines()
        except FileNotFoundError:
            return []

    RAN = "koreader --kual --asap /Books"

    def test_stopped_and_started_again(self):
        subprocess.run(**self.command())
        self.assertEqual(self.log(), ["stop statusbar", self.RAN, "start statusbar"])

    def test_comes_back_after_a_crash(self):
        self.koreader(code=139)
        subprocess.run(**self.command())
        self.assertEqual(self.log()[-1], "start statusbar")

    def test_comes_back_when_ended_from_outside(self):
        self.koreader(extra="sleep 1")
        p = subprocess.Popen(**self.command())
        time.sleep(0.4)
        p.send_signal(signal.SIGTERM)
        p.wait(timeout=10)
        self.assertEqual(self.log()[-1], "start statusbar")

    def test_left_to_a_koreader_that_does_it(self):
        self.koreader(extra="# statusbar")
        subprocess.run(**self.command())
        self.assertEqual(self.log(), [self.RAN])

    def test_older_firmware_has_none(self):
        os.remove(os.path.join(self.dir.name, "upstart", "statusbar.conf"))
        subprocess.run(**self.command())
        self.assertEqual(self.log(), [self.RAN])


if __name__ == "__main__":
    unittest.main()
