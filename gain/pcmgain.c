/* pcmgain: the volume control and equalizer of the read-along player.
 *
 *   pcmgain <volume-file> <channels> <rate> [<eq-file>]
 *
 * Copies signed 16-bit little-endian sound from standard input to standard
 * output, made quieter by the volume in the file, a whole number from 0 (silent)
 * to 100 (unchanged). It can only make sound quieter, never louder. The file is
 * looked at about 50 times a second, so a change is heard at once: down in
 * 50 ms, up over most of a second.
 *
 * It begins with 200 ms of silence. The Kindle's mixer starts a new stream at
 * full volume and takes 50 ms to come down to what is set.
 *
 * Without a readable volume it stays silent. The scale follows loudness: half
 * as loud (-10 dB) at 50, a quarter (-20 dB) at 25.
 *
 * The equalizer file holds six whole numbers, -12 to 12 dB, for 100 (shelf),
 * 250, 630, 1600, 4000 and 10000 Hz (shelf). A boost never makes any frequency
 * louder than volume 100 without equalizer is: where boost and volume together
 * would go past that, everything is turned down by the difference. A file that
 * is missing or not understood changes nothing.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define BYTES 4096
#define LEAD_MS 200
#define BANDS 6
#define EQ_MAX 12

/* 0..100, or -1 when there is no whole number in the file */
static int volume(const char *path) {
    char s[16];
    int fd = open(path, O_RDONLY | O_CLOEXEC), v = 0, i = 0;
    ssize_t n;
    if (fd < 0) return -1;
    n = read(fd, s, sizeof s - 1);
    close(fd);
    while (i < n && s[i] >= '0' && s[i] <= '9' && i < 6) v = v * 10 + (s[i++] - '0');
    if (i == 0 || (i < n && s[i] != '\n')) return -1;
    return v > 100 ? 100 : v;
}

static float gain_of(int v) { return v <= 0 ? 0.f : v >= 100 ? 1.f : (float)pow(v / 100.0, 1.6609640474); }

static int put(const void *buf, size_t n) {
    const char *p = buf;
    while (n) {
        ssize_t w = write(1, p, n);
        if (w < 0) { if (errno == EINTR) continue; return -1; }
        p += w; n -= (size_t)w;
    }
    return 0;
}

/* fills the buffer unless the sound ends */
static size_t get(void *buf, size_t n) {
    size_t have = 0;
    while (have < n) {
        ssize_t r = read(0, (char *)buf + have, n - have);
        if (r < 0) { if (errno == EINTR) continue; break; }
        if (r == 0) break;
        have += (size_t)r;
    }
    return have;
}

/* ---- equalizer: six biquads (after R. Bristow-Johnson's cookbook) */
/* the two shelves turn at 150 and 7000 Hz, so that 100 and 10000 get most of it */
static const float FREQ[BANDS] = { 150, 250, 630, 1600, 4000, 7000 };
typedef struct { float b0, b1, b2, a1, a2; } Coef;

/* 1 and the numbers, or 0 when the file does not hold six of them */
static int eq_file(const char *path, int *db) {
    char s[64], *p = s, *e;
    int fd = path ? open(path, O_RDONLY | O_CLOEXEC) : -1, i, got[BANDS];
    ssize_t n;
    if (fd < 0) return 0;
    n = read(fd, s, sizeof s - 1);
    close(fd);
    if (n <= 0) return 0;
    s[n] = 0;
    for (i = 0; i < BANDS; i++) {
        long v = strtol(p, &e, 10);
        if (e == p || v < -EQ_MAX || v > EQ_MAX) return 0;
        got[i] = (int)v; p = e;
    }
    while (*p == ' ' || *p == '\n') p++;
    if (*p) return 0;
    memcpy(db, got, sizeof got);
    return 1;
}

static void design(int band, float db, int rate, Coef *c) {
    double A = pow(10, db / 40), w = 2 * M_PI * FREQ[band] / rate, cs = cos(w), sn = sin(w), a0;
    if (band == 0 || band == BANDS - 1) {
        double k = band == 0 ? 1 : -1, al = sn / 2 * sqrt(2.0), r = 2 * sqrt(A) * al;
        a0 = (A + 1) + k * (A - 1) * cs + r;
        c->b0 = A * ((A + 1) - k * (A - 1) * cs + r) / a0;
        c->b1 = k * 2 * A * ((A - 1) - k * (A + 1) * cs) / a0;
        c->b2 = A * ((A + 1) - k * (A - 1) * cs - r) / a0;
        c->a1 = -k * 2 * ((A - 1) + k * (A + 1) * cs) / a0;
        c->a2 = ((A + 1) + k * (A - 1) * cs - r) / a0;
    } else {
        double al = sn / (2 * 1.1);
        a0 = 1 + al / A;
        c->b0 = (1 + al * A) / a0; c->b1 = -2 * cs / a0; c->b2 = (1 - al * A) / a0;
        c->a1 = -2 * cs / a0; c->a2 = (1 - al / A) / a0;
    }
}

/* the loudest point of the six together, 10 Hz to 22 kHz */
static float peak(const Coef *c, int rate) {
    double top = 0;
    int i, k;
    for (i = 0; i <= 160; i++) {
        double f = 10 * pow(2200, i / 160.0), w = 2 * M_PI * f / rate, m = 1;
        double c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w);
        if (f > rate / 2.05) break;
        for (k = 0; k < BANDS; k++) {
            double nr = c[k].b0 + c[k].b1 * c1 + c[k].b2 * c2, ni = c[k].b1 * s1 + c[k].b2 * s2;
            double dr = 1 + c[k].a1 * c1 + c[k].a2 * c2, di = c[k].a1 * s1 + c[k].a2 * s2;
            m *= sqrt((nr * nr + ni * ni) / (dr * dr + di * di));
        }
        if (m > top) top = m;
    }
    return (float)top;
}

static uint32_t seed = 0x1234567;
static float rnd(void) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return (float)seed / 4294967296.f; }

int main(int argc, char **argv) {
    static int16_t b[BYTES / 2];
    static float z[2][BANDS][2];
    const char *eqf = argc == 5 ? argv[4] : NULL;
    int eq[BANDS] = { 0 }, new_eq[BANDS] = { 0 }, k, moving = 0, flat = 1;
    float at[BANDS] = { 0 }, top_now = 1.f, top_goal = 1.f;
    Coef co[BANDS], goal[BANDS];
    int ch, rate, v, last = 0;
    float g = 0.f, up, down;
    size_t n;
    long lead;
    if (argc != 4 && argc != 5) return 2;
    ch = atoi(argv[2]); rate = atoi(argv[3]);
    if (ch < 1 || ch > 2 || rate < 8000 || rate > 192000) return 2;
    fcntl(1, F_SETPIPE_SZ, 8192);   /* little sound waits behind the control */
    up = 1.f / (0.8f * rate); down = 1.f / (0.05f * rate);
    for (lead = (long)rate * LEAD_MS / 1000 * ch * 2; lead > 0; lead -= BYTES) {
        memset(b, 0, sizeof b);
        if (put(b, lead < BYTES ? (size_t)lead : BYTES)) return 1;
    }
    for (k = 0; k < BANDS; k++) design(k, 0, rate, &co[k]);
    /* what is set before the start is there from the start */
    if (eq_file(eqf, eq))
        for (k = 0; k < BANDS; k++) {
            at[k] = eq[k]; design(k, at[k], rate, &co[k]);
            if (eq[k]) flat = 0;
        }
    top_now = top_goal = flat ? 1.f : peak(co, rate);
    memcpy(new_eq, eq, sizeof eq);
    while ((n = get(b, BYTES)) > 0) {
        size_t f, frames = n / 2 / ch;
        float want;
        v = volume(argv[1]);
        if (v >= 0) last = v;
        want = gain_of(last);
        if (eq_file(eqf, new_eq) && memcmp(new_eq, eq, sizeof eq)) {
            memcpy(eq, new_eq, sizeof eq);
            for (k = 0; k < BANDS; k++) design(k, eq[k], rate, &goal[k]);
            top_goal = peak(goal, rate);
            moving = 1; flat = 0;
        }
        if (moving) {
            /* one dB every block (about 20 ms): no clicks */
            moving = 0;
            for (k = 0; k < BANDS; k++) {
                float d = eq[k] - at[k];
                if (d == 0) continue;
                at[k] += d > 1 ? 1 : d < -1 ? -1 : d;
                design(k, at[k], rate, &co[k]);
                if (at[k] != eq[k]) moving = 1;
            }
            top_now = peak(co, rate);
            if (!moving) {
                for (k = 0, flat = 1; k < BANDS; k++) if (eq[k]) flat = 0;
                if (flat) { memset(z, 0, sizeof z); top_now = top_goal = 1.f; }
            }
        }
        {   /* boost and volume together stay at or below volume 100 */
            float top = top_now > top_goal ? top_now : top_goal;
            if (top * want > 1.f) want = 1.f / top;
        }
        for (f = 0; f < frames; f++) {
            int c;
            if (g < want) { g += up; if (g > want) g = want; }
            else if (g > want) { g -= down; if (g < want) g = want; }
            for (c = 0; c < ch; c++) {
                int16_t *s = &b[f * ch + c];
                float in = *s;
                if (!flat)
                    for (k = 0; k < BANDS; k++) {
                        const Coef *q = &co[k];
                        float *m = z[c][k], y = q->b0 * in + m[0];
                        m[0] = q->b1 * in - q->a1 * y + m[1];
                        m[1] = q->b2 * in - q->a2 * y;
                        in = y;
                    }
                if (g <= 0.f) *s = 0;
                else if (g < 1.f || !flat) {
                    /* dithered, so that quiet speech stays clean */
                    float x = in * g + (rnd() - rnd());
                    long r = lrintf(x);
                    *s = (int16_t)(r > 32767 ? 32767 : r < -32768 ? -32768 : r);
                }
            }
        }
        /* numbers this small are slow to work with and cannot be heard */
        for (k = 0; k < BANDS * 4; k++) {
            float *m = &z[0][0][0] + k;
            if (fabsf(*m) < 1e-12f) *m = 0;
        }
        if (put(b, frames * ch * 2)) return 1;
        if (n < BYTES) break;
    }
    return 0;
}
