"""The app opening by itself: launcher/autostart, with a made-up Kindle."""
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
AUTO = os.path.join(ROOT, "launcher", "autostart")
SHELLS = [s for s in (["dash"], ["busybox", "ash"], ["sh"]) if shutil.which(s[0])]


class Kindle(unittest.TestCase):
    shell = SHELLS[0]

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = tmp.name
        for d in ("us/documents", "bin", "udc/usb"):
            os.makedirs(os.path.join(self.dir, d))
        self.write("udc/usb/state", "not attached\n")
        self.program("lipc-get-prop", 'cat "%s/active" 2>/dev/null' % self.dir)
        self.program("pgrep", 'exit 1')
        self.write("active", "com.lab126.KPPMainApp\n")

    def write(self, name, text):
        with open(os.path.join(self.dir, name), "w") as f:
            f.write(text)

    def read(self, name):
        try:
            with open(os.path.join(self.dir, name)) as f:
                return f.read()
        except OSError:
            return None

    def program(self, name, body):
        self.write("bin/" + name, "#!/bin/sh\n%s\n" % body)
        os.chmod(os.path.join(self.dir, "bin", name), 0o755)

    def tile(self, *codes):
        """Each opening ends with the next of these codes, the last one for ever."""
        self.write("us/documents/Immersive Reader.sh",
                   'echo x >> "%s/opened"\nn=$(wc -l < "%s/opened")\nset -- %s\n[ "$n" -le $# ] || n=$#\n'
                   'shift $((n - 1))\nexit $1\n' % (self.dir, self.dir, " ".join(map(str, codes))))

    def start(self, **env):
        env = dict(os.environ, PATH=os.path.join(self.dir, "bin") + os.pathsep + os.environ["PATH"],
                   KINDLE_DRIVE=os.path.join(self.dir, "us"), KINDLE_STATE=os.path.join(self.dir, "state"),
                   KINDLE_UDC=os.path.join(self.dir, "udc"), HOME_WAIT="1", HOME_DRAWS="0", AGAIN="0", **env)
        r = subprocess.run(self.shell + [os.path.join(AUTO, "start.sh")], env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual((r.returncode, r.stderr), (0, ""))
        return len((self.read("opened") or "").splitlines())

    def why(self):
        return self.read("state/start.log").splitlines()[-1]

    def test_opens_and_exit_is_the_way_to_the_kindle(self):
        self.tile(0)
        self.assertEqual(self.start(), 1)
        self.assertIn("exit was chosen", self.why())
        self.assertEqual(self.read("state/fails"), "0\n")

    def test_opens_again_after_a_crash(self):
        self.tile(1, 139, 0)
        self.assertEqual(self.start(), 3)
        self.assertIn("exit was chosen", self.why())

    def test_gives_up_after_three(self):
        self.tile(1)
        self.assertEqual(self.start(), 3)
        self.assertIn("did not stay open", self.why())
        self.assertEqual(self.start(), 6)       # and tries again at the next start

    def test_a_kindle_that_hangs_with_it_comes_up_without_it(self):
        """Every opening ended with the Kindle being restarted by hand: nothing was written afterwards."""
        self.tile(0)
        self.write("us/x", "")
        os.mkdir(os.path.join(self.dir, "state"))
        self.write("state/fails", "3\n")
        self.assertEqual(self.start(), 0)
        self.assertIn("did not stay open 3 times", self.why())
        self.assertEqual(self.start(), 1)

    def test_a_long_session_forgets_the_failures(self):
        os.mkdir(os.path.join(self.dir, "state"))
        self.write("state/fails", "2\n")
        self.write("us/documents/Immersive Reader.sh", 'sleep 2; cat "%s/state/fails" > "%s/seen"\nexit 0\n' % (self.dir, self.dir))
        self.start(STEADY="1")
        self.assertEqual(self.read("seen"), "0\n")

    def test_the_ways_out(self):
        self.tile(0)
        for name in ("NO-IMMERSIVE", "no-immersive.txt"):
            self.write("us/" + name, "")
            self.assertEqual(self.start(), 0)
            self.assertIn("a file says so", self.why())
            os.remove(os.path.join(self.dir, "us", name))
        self.write("udc/usb/state", "configured\n")
        self.assertEqual(self.start(), 0)
        self.assertIn("computer", self.why())
        self.write("udc/usb/state", "powered\n")        # a charger is no computer
        self.assertEqual(self.start(), 1)
        self.program("pgrep", "exit 0")
        self.assertEqual(self.start(), 1)
        self.assertIn("open already", self.why())

    def test_waits_for_the_home_screen_but_not_for_ever(self):
        self.tile(0)
        self.write("active", "\n")
        self.assertEqual(self.start(), 1)

    def test_no_app(self):
        self.assertEqual(self.start(), 0)

    def test_setup(self):
        etc = os.path.join(self.dir, "etc")
        os.mkdir(etc)
        self.write("etc/framework.conf", "amazon's\n")

        def setup(what):
            r = subprocess.run(self.shell + [os.path.join(AUTO, "setup.sh"), what], capture_output=True, text=True,
                               env=dict(os.environ, KINDLE_UPSTART=etc))
            return r.returncode, r.stdout.strip()
        self.assertEqual(setup("status"), (0, "off"))
        self.assertEqual(setup("off"), (0, "off"))
        for _ in range(2):
            self.assertEqual(setup("on"), (0, "on"))
        self.assertEqual(setup("status"), (0, "on"))
        self.assertEqual(sorted(os.listdir(etc)), ["framework.conf", "immersive.conf"])
        self.assertEqual(setup("off"), (0, "off"))
        self.assertEqual(os.listdir(etc), ["framework.conf"])
        self.assertEqual(self.read("etc/framework.conf"), "amazon's\n")
        self.assertEqual(setup("maybe")[0], 2)


for shell in SHELLS[1:2]:
    globals()["KindleIn_" + shell[-1]] = type("KindleIn_" + shell[-1], (Kindle,), {"shell": shell})

if __name__ == "__main__":
    unittest.main()
