"""Tests for gain/pcmgain.c. Run from the repository root; GAIN names the program (words, so an emulator can go first)."""
import array, math, os, subprocess, tempfile, threading, time, unittest

GAIN = os.environ.get("GAIN", "gain/pcmgain-host").split()
RATE = 48000
LEAD = RATE // 5

def tone(seconds, amp=20000):
    a = array.array("h")
    for i in range(int(RATE * seconds)):
        s = int(amp * math.sin(2 * math.pi * 440 * i / RATE)); a.append(s); a.append(s)
    return a.tobytes()

def level(raw, a, b):
    s = array.array("h"); s.frombytes(raw)
    part = s[int(a * RATE) * 2:int(b * RATE) * 2]
    return math.sqrt(sum(x * x for x in part) / len(part))

class Gain(unittest.TestCase):
    def setUp(self):
        self.f = tempfile.NamedTemporaryFile("w", delete=False); self.f.close()
    def tearDown(self): os.unlink(self.f.name)
    def vol(self, v):
        with open(self.f.name, "w") as f: f.write(v)
    def run_(self, v, data, ch="2"):
        self.vol(v)
        r = subprocess.run(GAIN + [self.f.name, ch, str(RATE)], input=data, stdout=subprocess.PIPE)
        self.assertEqual(r.returncode, 0); return r.stdout
    def test_levels(self):
        t = tone(1.5); full = level(t, 1, 1.4)
        for v, want in ((100, 0), (75, -4.15), (50, -10), (25, -20), (10, -33.2), (5, -43.2)):
            got = 20 * math.log10(level(self.run_(f"{v}\n", t), 1.2, 1.6) / full)
            self.assertAlmostEqual(got, want, delta=0.3, msg=f"volume {v}")
    def test_never_louder(self):
        t = tone(1.5, 32767); src = max(abs(x) for x in array.array("h", t))
        for v in ("100\n", "101\n", "250\n", "999999\n", "9999999999\n"):
            out = array.array("h"); out.frombytes(self.run_(v, t))
            self.assertLessEqual(max(abs(x) for x in out), src, v)
    def test_silent(self):
        t = tone(1)
        for v in ("0\n", "", "-5\n", "abc\n", "5x\n"):
            self.assertEqual(set(self.run_(v, t)), {0}, repr(v))
        self.f2 = self.f.name + ".missing"
        r = subprocess.run(GAIN + [self.f2, "2", str(RATE)], input=t, stdout=subprocess.PIPE)
        self.assertEqual(set(r.stdout), {0})
    def test_start_is_silent_then_rises(self):
        out = self.run_("100\n", tone(1.5))
        self.assertEqual(set(out[:LEAD * 4]), {0})
        self.assertLess(level(out, 0.2, 0.25), 0.1 * level(out, 1.2, 1.5))
        self.assertEqual(len(out), len(tone(1.5)) + LEAD * 4)
    def test_full_is_untouched(self):
        t = tone(2); out = self.run_("100\n", t)
        self.assertEqual(out[-RATE * 2:], t[-RATE * 2:])
    def test_odd_lengths_and_mono(self):
        self.assertEqual(len(self.run_("50\n", tone(0.1)[:4099 * 4 + 3])), LEAD * 4 + 4099 * 4)
        self.assertEqual(len(self.run_("50\n", b"\1\2" * 5001, "1")), LEAD * 2 + 5001 * 2)
    def test_change_while_playing(self):
        """played at the speed of a real sink: down is heard within 0.2 s, an emptied file changes nothing"""
        self.vol("100\n")
        p = subprocess.Popen(GAIN + [self.f.name, "2", str(RATE)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        data = tone(6)
        def feed():
            try: p.stdin.write(data)
            except BrokenPipeError: pass
            p.stdin.close()
        threading.Thread(target=feed, daemon=True).start()
        out = b""; t0 = time.time(); events = [(2.0, ""), (2.5, "0\n"), (3.5, "50\n")]
        while True:
            now = time.time() - t0
            if events and now >= events[0][0]: self.vol(events.pop(0)[1])
            if len(out) < now * RATE * 4:
                c = p.stdout.read(4096)
                if not c: break
                out += c
            else: time.sleep(0.005)
            if len(out) > 5 * RATE * 4: break
        p.stdout.close(); p.kill(); p.wait(); p.stdin.close()
        full = level(out, 1.4, 1.9)
        self.assertAlmostEqual(level(out, 2.1, 2.45) / full, 1, delta=0.02)
        self.assertEqual(level(out, 2.75, 3.4), 0)
        self.assertAlmostEqual(20 * math.log10(level(out, 4.3, 4.9) / full), -10, delta=0.5)
    # ---- equalizer
    BANDS = (100, 250, 630, 1600, 4000, 10000)
    def eq(self, vol, eq, freq, amp=8000, sec=1.6):
        """level of one frequency after volume and equalizer, in dB against what went in"""
        a = array.array("h")
        for i in range(int(RATE * sec)):
            s = int(amp * math.sin(2 * math.pi * freq * i / RATE)); a.append(s); a.append(s)
        self.vol(f"{vol}\n")
        with open(self.f.name + ".eq", "w") as f: f.write(eq)
        r = subprocess.run(GAIN + [self.f.name, "2", str(RATE), self.f.name + ".eq"], input=a.tobytes(), stdout=subprocess.PIPE)
        os.unlink(self.f.name + ".eq"); self.assertEqual(r.returncode, 0)
        return 20 * math.log10(level(r.stdout, 1.3, 1.7) / level(a.tobytes(), 1.1, 1.5))
    def test_eq_bands(self):
        for i, f in enumerate(self.BANDS):
            for db in (6, -9):
                e = [0] * 6; e[i] = db
                here = f if 0 < i < 5 else (30 if i == 0 else 18000)
                self.assertAlmostEqual(self.eq(50, " ".join(map(str, e)) + "\n", here), -10 + db, delta=0.5, msg=f"{f} Hz {db}")
                far = 4000 if i < 3 else 100
                self.assertAlmostEqual(self.eq(50, " ".join(map(str, e)) + "\n", far), -10, delta=1.0, msg=f"{f} Hz {db}, far off")
    def test_eq_never_past_the_top(self):
        for vol in (100, 75, 60):
            for e in ("12 12 12 12 12 12\n", "12 0 0 0 0 0\n", "0 0 0 12 12 0\n", "-12 12 -12 12 -12 12\n"):
                for f in (40, 100, 180, 250, 630, 1600, 2500, 4000, 10000, 16000):
                    self.assertLessEqual(self.eq(vol, e, f, sec=1.8), 0.1, f"volume {vol}, eq {e}, {f} Hz")
    def test_eq_bad_files(self):
        for e in ("", "1 2 3\n", "13 0 0 0 0 0\n", "a b c d e f\n", "6 0 0 0 0 0 0\n"):
            self.assertAlmostEqual(self.eq(50, e, 100), -10, delta=0.2, msg=repr(e))
    def test_eq_change_makes_no_click(self):
        """the largest jump between two samples stays that of the sound itself"""
        self.vol("50\n"); ef = self.f.name + ".eq"
        with open(ef, "w") as f: f.write("0 0 0 0 0 0\n")
        p = subprocess.Popen(GAIN + [self.f.name, "2", str(RATE), ef], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        a = array.array("h")
        for i in range(RATE * 4):
            s = int(20000 * math.sin(2 * math.pi * 100 * i / RATE)); a.append(s); a.append(s)
        def feed():
            try: p.stdin.write(a.tobytes())
            except BrokenPipeError: pass
            p.stdin.close()
        threading.Thread(target=feed, daemon=True).start()
        out = b""; t0 = time.time(); ev = [(1.6, "9 0 0 0 0 0\n"), (2.6, "-12 6 0 0 0 0\n")]
        while True:
            now = time.time() - t0
            if ev and now >= ev[0][0]:
                with open(ef + "t", "w") as f: f.write(ev.pop(0)[1])
                os.replace(ef + "t", ef)
            if len(out) < now * RATE * 4:
                c = p.stdout.read(4096)
                if not c: break
                out += c
            else: time.sleep(0.004)
        p.wait(); p.stdout.close(); os.unlink(ef)
        s = array.array("h"); s.frombytes(out); s = s[int(1.3 * RATE) * 2::2]
        jump = max(abs(s[i + 1] - s[i]) for i in range(len(s) - 1))
        self.assertGreater(level(out, 2.2, 2.5) / level(out, 1.3, 1.6), 2)
        self.assertLess(jump, 20000 * 0.3162 * 2.9 * 2 * math.pi * 100 / RATE * 1.25 + 4)
    def test_reader_gone(self):
        p = subprocess.Popen(GAIN + [self.f.name, "2", str(RATE)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        p.stdout.close()
        try: p.stdin.write(tone(2)); p.stdin.close()
        except (BrokenPipeError, ConnectionResetError): pass
        self.assertNotEqual(p.wait(5), 0)

if __name__ == "__main__": unittest.main()
