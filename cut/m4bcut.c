/* m4bcut: a long M4B, cut into parts while it is being downloaded.
 *
 *   m4bcut plan MOOV SECONDS             a line for each part: "OFFSET BYTES SECONDS"
 *   m4bcut part MOOV SECONDS N OUT       part N (from 0): its bytes on standard input
 *   m4bcut head                          "TYPE SIZE" of the box that begins on standard input
 *
 * MOOV is a file with the audiobook's "moov" box, its table of contents, as it is in
 * the file, header included. That is all that has to be known beforehand. OFFSET and
 * BYTES say which bytes of the audiobook hold a part, so each can be asked for by
 * itself, in any order, and again when the connection breaks.
 *
 * Why: that table has an entry for every 23 ms of sound, and FFmpeg wants all of it in
 * memory. For a book of 50 hours that is more than a Kindle has. Each part gets a
 * small table of its own. The sound is copied, not converted, and the parts together
 * are exactly as long as the whole, so times in the book stay what they were.
 *
 * Ends with 0 when all went well, 2 for wrong arguments, 3 for a file it can't cut
 * (then it has to be played in one piece), 1 for anything else.
 */
#define _FILE_OFFSET_BITS 64
#define _GNU_SOURCE
#include <fcntl.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct { const uint8_t *p; uint64_t n; } box;       /* what is in a box, without its header */

static void quit(int code, const char *why) { fprintf(stderr, "m4bcut: %s\n", why); exit(code); }
static uint32_t u32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static uint64_t u64(const uint8_t *p) { return (uint64_t)u32(p) << 32 | u32(p + 4); }

/* the box at b->p + *at; moves *at behind it. 0 at the end or when it makes no sense */
static int next(const box *b, uint64_t *at, char type[5], box *in, box *whole) {
    uint64_t left = b->n - *at, size, head = 8;
    const uint8_t *p = b->p + *at;
    if (*at > b->n || left < 8) return 0;
    size = u32(p);
    memcpy(type, p + 4, 4); type[4] = 0;
    if (size == 1) { if (left < 16) return 0; size = u64(p + 8); head = 16; }
    else if (size == 0) size = left;
    if (size < head || size > left) return 0;
    in->p = p + head; in->n = size - head;
    if (whole) { whole->p = p; whole->n = size; }
    *at += size;
    return 1;
}

static int find(const box *b, const char *want, box *in, box *whole) {
    uint64_t at = 0; char type[5];
    while (next(b, &at, type, in, whole)) if (!strcmp(type, want)) return 1;
    return 0;
}

/* a table: version and flags, a count, then entries of a fixed size */
typedef struct { const uint8_t *p; uint32_t n; } table;
static table entries(const box *stbl, const char *name, unsigned each, int must) {
    box b; table t = { 0, 0 };
    if (!find(stbl, name, &b, 0)) { if (must) quit(3, "a table is missing"); return t; }
    if (b.n < 8) quit(3, "a table is too short");
    t.n = u32(b.p + 4); t.p = b.p + 8;
    if ((uint64_t)t.n * each > b.n - 8) quit(3, "a table is cut off");
    return t;
}

static struct {
    uint32_t scale, samples, fixed;      /* ticks per second; pieces of sound; their size if all are alike */
    const uint8_t *sizes;
    table stts, stsc, chunks; int wide;
    box stsd, mdhd_lang;
} t;

static uint32_t size_of(uint32_t i) { return t.fixed ? t.fixed : u32(t.sizes + 4ull * i); }

static void read_moov(const char *name) {
    int fd = open(name, O_RDONLY); struct stat st; box file, moov, trak, mdia, b, minf, stbl; uint64_t at = 0; char type[5]; int found = 0;
    if (fd < 0 || fstat(fd, &st) || st.st_size < 8) quit(1, "cannot read the table of contents");
    file.n = st.st_size;
    file.p = mmap(0, file.n, PROT_READ, MAP_PRIVATE, fd, 0);
    if (file.p == MAP_FAILED) quit(1, "cannot read the table of contents");
    if (!find(&file, "moov", &moov, 0)) quit(3, "no moov box");
    if (find(&moov, "mvex", &b, 0)) quit(3, "the file is in fragments");
    while (!found && next(&moov, &at, type, &trak, 0)) {
        if (strcmp(type, "trak") || !find(&trak, "mdia", &mdia, 0) || !find(&mdia, "hdlr", &b, 0)) continue;
        found = b.n >= 12 && !memcmp(b.p + 8, "soun", 4);
    }
    if (!found) quit(3, "no sound in it");
    if (!find(&mdia, "mdhd", &b, 0) || b.n < 24) quit(3, "no mdhd box");
    t.scale = b.p[0] == 1 ? (b.n < 36 ? 0 : u32(b.p + 20)) : u32(b.p + 12);
    if (!t.scale) quit(3, "no time scale");
    if (!find(&mdia, "minf", &minf, 0) || !find(&minf, "stbl", &stbl, 0)) quit(3, "no sample table");
    if (!find(&stbl, "stsd", &b, &t.stsd) || b.n < 8 || u32(b.p + 4) != 1) quit(3, "more than one kind of sound");
    if (!find(&stbl, "stsz", &b, 0) || b.n < 12) quit(3, "no stsz box");
    t.fixed = u32(b.p + 4); t.samples = u32(b.p + 8); t.sizes = b.p + 12;
    if (!t.samples || (!t.fixed && 4ull * t.samples > b.n - 12)) quit(3, "stsz is cut off");
    t.stts = entries(&stbl, "stts", 8, 1);
    t.stsc = entries(&stbl, "stsc", 12, 1);
    t.chunks = entries(&stbl, "stco", 4, 0);
    if (!t.chunks.p) { t.chunks = entries(&stbl, "co64", 8, 1); t.wide = 1; }
    if (!t.stts.n || !t.stsc.n || !t.chunks.n) quit(3, "an empty table");
}

/* goes through all samples in order: where each is, and how long it lasts */
typedef struct {
    uint32_t i, chunk, in_chunk, per_chunk, stsc, stts, stts_left; uint64_t at, time; uint32_t lasts; } walk;

static uint64_t chunk_at(uint32_t c) {
    if (c >= t.chunks.n) quit(3, "more sound than places for it");
    return t.wide ? u64(t.chunks.p + 8ull * c) : u32(t.chunks.p + 4ull * c);
}
static void load(walk *w) {
    while (!w->stts_left) {
        if (w->stts >= t.stts.n) quit(3, "more sound than time");
        w->stts_left = u32(t.stts.p + 8ull * w->stts); w->lasts = u32(t.stts.p + 8ull * w->stts + 4); w->stts++;
    }
}
static void begin(walk *w) {
    memset(w, 0, sizeof *w);
    w->per_chunk = u32(t.stsc.p + 4); w->at = chunk_at(0); load(w);
    if (!w->per_chunk) quit(3, "an empty chunk");
}
/* 0 after the last one */
static int step(walk *w) {
    w->at += size_of(w->i); w->time += w->lasts; w->stts_left--;
    if (++w->i >= t.samples) return 0;
    load(w);
    if (++w->in_chunk >= w->per_chunk) {
        w->in_chunk = 0; w->chunk++;
        while (w->stsc + 1 < t.stsc.n && u32(t.stsc.p + 12ull * (w->stsc + 1)) <= w->chunk + 1) w->stsc++;
        w->per_chunk = u32(t.stsc.p + 12ull * w->stsc + 4);
        if (!w->per_chunk) quit(3, "an empty chunk");
        w->at = chunk_at(w->chunk);
    }
    return 1;
}

/* ------------------------------------------------------------------ writing a part */

static uint8_t *out; static size_t used, room;
static void put(const void *p, size_t n) {
    if (used + n > room) { room = (used + n) * 2 + 4096; out = realloc(out, room); if (!out) quit(1, "out of memory"); }
    if (p) memcpy(out + used, p, n); else memset(out + used, 0, n);
    used += n;
}
static void w32(uint32_t v) { uint8_t b[4] = { v >> 24, v >> 16, v >> 8, v }; put(b, 4); }
static void w16(uint16_t v) { uint8_t b[2] = { v >> 8, v }; put(b, 2); }
static size_t open_box(const char *type) { size_t at = used; w32(0); put(type, 4); return at; }
static void close_box(size_t at) { uint32_t n = used - at; out[at] = n >> 24; out[at + 1] = n >> 16; out[at + 2] = n >> 8; out[at + 3] = n; }
static void matrix(void) {
    static const uint32_t m[9] = { 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 };
    for (int i = 0; i < 9; i++) w32(m[i]);
}

/* the table of contents of a part: samples from..to, their data at `data` */
static void moov(walk *w, uint32_t to, uint32_t data) {
    uint32_t from = w->i, runs = 0; uint64_t length = 0; size_t a = open_box("moov"), b, c, d, e, f, count;
    /* times first: they give the length */
    size_t mvhd = open_box("mvhd"); w32(0); w32(0); w32(0); w32(t.scale); size_t len1 = used; w32(0);
    w32(0x10000); w16(0x100); put(0, 10); matrix(); put(0, 24); w32(2); close_box(mvhd);
    b = open_box("trak");
    c = open_box("tkhd"); w32(7); w32(0); w32(0); w32(1); w32(0); size_t len2 = used; w32(0); put(0, 8); w16(0); w16(0); w16(0x100); w16(0); matrix(); w32(0); w32(0); close_box(c);
    c = open_box("mdia");
    d = open_box("mdhd"); w32(0); w32(0); w32(0); w32(t.scale); size_t len3 = used; w32(0); w16(0x55c4); w16(0); close_box(d);
    d = open_box("hdlr"); w32(0); w32(0); put("soun", 4); put(0, 12); put("sound", 6); close_box(d);
    d = open_box("minf");
    e = open_box("smhd"); w32(0); w32(0); close_box(e);
    e = open_box("dinf"); f = open_box("dref"); w32(0); w32(1); size_t u = open_box("url "); w32(1); close_box(u); close_box(f); close_box(e);
    e = open_box("stbl");
    put(t.stsd.p, t.stsd.n);
    f = open_box("stts"); w32(0); count = used; w32(0);
    for (uint32_t n = 0, last = 0;;) {
        if (n && w->lasts != last) { w32(n); w32(last); runs++; n = 0; }
        last = w->lasts; n++; length += last;
        if (w->i + 1 >= to || !step(w)) { w32(n); w32(last); runs++; break; }
    }
    { uint8_t *p = out + count; p[0] = runs >> 24; p[1] = runs >> 16; p[2] = runs >> 8; p[3] = runs; }
    close_box(f);
    f = open_box("stsc"); w32(0); w32(1); w32(1); w32(to - from); w32(1); close_box(f);
    f = open_box("stsz"); w32(0); w32(t.fixed); w32(to - from);
    if (!t.fixed) put(t.sizes + 4ull * from, 4ull * (to - from));
    close_box(f);
    f = open_box("stco"); w32(0); w32(1); w32(data); close_box(f);
    close_box(e); close_box(d); close_box(c); close_box(b); close_box(a);
    if (length > UINT32_MAX) quit(3, "a part is too long");
    size_t where[3] = { len1, len2, len3 };
    for (int i = 0; i < 3; i++) { uint8_t *p = out + where[i]; p[0] = length >> 24; p[1] = length >> 16; p[2] = length >> 8; p[3] = length; }
}

/* the sound itself: from standard input, which begins at byte `pos` of the audiobook */
static void copy(walk *w, uint32_t to, uint64_t pos, FILE *f) {
    static uint8_t buf[65536];
    for (;;) {
        uint64_t skip = w->at - pos, n = size_of(w->i);
        if (w->at < pos) quit(3, "the sound is not in order");
        while (skip) { size_t k = fread(buf, 1, skip < sizeof buf ? skip : sizeof buf, stdin); if (!k) quit(1, "the download is cut off"); skip -= k; pos += k; }
        while (n) { size_t k = fread(buf, 1, n < sizeof buf ? n : sizeof buf, stdin); if (!k) quit(1, "the download is cut off"); if (fwrite(buf, 1, k, f) != k) quit(1, "cannot write"); n -= k; pos += k; }
        if (w->i + 1 >= to || !step(w)) return;
    }
}

/* to find the moov box from 16 bytes at a time. SIZE is 0 for "up to the end" */
static int head(void) {
    uint8_t b[16]; size_t n = fread(b, 1, 16, stdin); uint64_t size;
    if (n < 8) quit(3, "no box here");
    size = u32(b);
    if (size == 1) { if (n < 16) quit(3, "no box here"); size = u64(b + 8); if (size < 16) quit(3, "no box here"); }
    else if (size && size < 8) quit(3, "no box here");
    for (int i = 4; i < 8; i++) if (b[i] <= ' ' || b[i] > '~') b[i] = '?';
    printf("%.4s %" PRIu64 "\n", (char *)b + 4, size);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "head")) return head();
    int plan = argc == 4 && !strcmp(argv[1], "plan"), part = argc == 6 && !strcmp(argv[1], "part");
    if (!plan && !part) quit(2, "usage: m4bcut plan MOOV SECONDS | part MOOV SECONDS N OUT");
    double seconds = atof(argv[3]); long want = part ? atol(argv[4]) : -1, no = 0;
    if (seconds < 1 || (part && want < 0)) quit(2, "wrong number");
    read_moov(argv[2]);
    walk w, first; int more;
    begin(&w);
    do {
        uint64_t end, stop = (uint64_t)((no + 1) * seconds * t.scale), bytes = 0; uint32_t to; double long_;
        first = w;
        do { uint32_t n = size_of(w.i); if (w.at < first.at) quit(3, "the sound is not in order"); end = w.at + n; bytes += n; more = step(&w); } while (more && w.time < stop);
        to = w.i; long_ = (double)(w.time - first.time) / t.scale;
        if (plan) printf("%" PRIu64 " %" PRIu64 " %.6f\n", first.at, end - first.at, long_);
        if (no == want) {
            if (bytes > 0x7fffff00) quit(3, "a part is too big");
            FILE *f = fopen(argv[5], "wb"); walk again = first; size_t mdat;
            if (!f) quit(1, "cannot write");
            size_t a = open_box("ftyp"); put("M4A ", 4); w32(0); put("M4A mp42isom", 12); close_box(a);
            mdat = used; w32((uint32_t)bytes + 8); put("mdat", 4);
            if (fwrite(out, 1, used, f) != used) quit(1, "cannot write");
            used = 0;
            copy(&again, to, first.at, f);
            again = first;
            moov(&again, to, (uint32_t)mdat + 8);
            if (fwrite(out, 1, used, f) != used || fflush(f) || fsync(fileno(f)) || fclose(f)) quit(1, "cannot write");
            return 0;
        }
        no++;
    } while (more);
    if (part) quit(2, "there is no such part");
    return 0;
}
