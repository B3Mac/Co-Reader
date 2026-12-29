#!/usr/bin/env python3
"""Timing files from a Storyteller book, or any EPUB 3 with read-along narration.

    tools/from_storyteller.py "The Book (readaloud).epub" "The Book.epub" ["The Book.m4b"]

Storyteller (https://storyteller-platform.dev) lines up an ebook and its audiobook
and writes an EPUB with the narration in it: "media overlays", a time for each
sentence or word. This reads those times and writes The Book.words.txt and
The Book.words.bin next to the second file, the plain EPUB that is on the Kindle.

Give the audiobook too when the one on the Kindle is a single file and the one in
the Storyteller book was cut into pieces: its length is used to check that they are
the same recording and to put the pieces exactly where they belong.
"""
import argparse
import bisect
import os
import posixpath
import re
import subprocess
import sys
import tempfile
import urllib.parse
import xml.etree.ElementTree as ET
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_sync  # noqa: E402

AUDIO_ONLY = "storyteller:audio-only"       # a stretch without text
GUESSED = ("storyteller:unmatched", "storyteller:dropped")      # text it did not hear anybody read
MARK = re.compile("\ue000(\\d+)\ue001")


class NotReadAlong(ValueError):
    pass


def local(tag):
    return tag.rsplit("}", 1)[-1]


def seconds(value):
    """A SMIL clock value: 12.5s, 300ms, 2min, 1h, 01:02:03.5, 02:03 or 12.5"""
    v = value.strip()
    if ":" in v:
        t = 0.0
        for part in v.split(":"):
            t = t * 60 + float(part)
        return t
    m = re.fullmatch(r"([\d.]+)\s*(h|min|s|ms)?", v)
    if not m:
        raise ValueError("not a time: %r" % value)
    return float(m[1]) * {"h": 3600, "min": 60, "s": 1, "ms": 0.001, None: 1}[m[2]]


def join(base, href):
    """The zip name a link in the file `base` leads to, and its #fragment."""
    path, _, fragment = href.partition("#")
    path = urllib.parse.unquote(path)
    name = posixpath.normpath(posixpath.join(posixpath.dirname(base), path)) if path else base
    return name, urllib.parse.unquote(fragment)


def natural(name):
    """Sorts 2 before 10, as Storyteller does."""
    return [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in re.split(r"(\d+)", name.lower()) if p]


def package(zf):
    """[(page, its overlay or None)] in reading order, and the audio files in theirs."""
    root = ET.fromstring(zf.read("META-INF/container.xml"))
    opf = next(e.get("full-path") for e in root.iter() if local(e.tag) == "rootfile")
    items, spine, audio = {}, [], []
    for e in ET.fromstring(zf.read(opf)).iter():
        if local(e.tag) == "item":
            name = join(opf, e.get("href"))[0]
            items[e.get("id")] = (name, e.get("media-overlay"))
            if (e.get("media-type") or "").startswith(("audio/", "video/mp4")):
                audio.append(name)
        elif local(e.tag) == "itemref":
            spine.append(e.get("idref"))
    pages = [(items[i][0], items.get(items[i][1], (None,))[0]) for i in spine if i in items]
    return pages, sorted(audio, key=natural)


def clips(zf, smil):
    """{page: {fragment: [(audio file, begin, end), …]}} of one overlay. The list is
    empty for text that Storyteller did not find in the audio: it gives that a place
    too, in whatever silence there is."""
    found = {}
    for par in ET.fromstring(zf.read(smil)).iter():
        if local(par.tag) != "par":
            continue
        kind = next((v for k, v in par.attrib.items() if local(k) == "type"), "")
        text = next((e for e in par if local(e.tag) == "text"), None)
        audio = next((e for e in par if local(e.tag) == "audio"), None)
        kind = kind.split()
        if AUDIO_ONLY in kind or text is None or audio is None or audio.get("clipEnd") is None:
            continue
        page, fragment = join(smil, text.get("src"))
        clip = (join(smil, audio.get("src"))[0], seconds(audio.get("clipBegin") or "0"),
                seconds(audio.get("clipEnd")))
        spot = found.setdefault(page, {}).setdefault(fragment, [])
        if not any(k in GUESSED for k in kind):
            spot.append(clip)
    return found


class Marked(build_sync.TextExtract):
    """The page's text as build_sync reads it, with a mark where each clip starts."""

    def __init__(self, spots):
        super().__init__()
        self.spots = spots      # {fragment: number}

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        n = self.spots.get(dict(attrs).get("id"))
        if n is not None and not self.skip:
            self.parts.append("\ue000%d\ue001" % n)


def marked_words(raw, spots):
    """[(word, number of the clip that starts at it, or None)] of one page.

    The words come out as build_sync.book_words gives them. A mark in front of
    something that is no word, such as a dash, goes to the next word, and so does
    one in the middle of a word: "gone—<mark>Then"."""
    p = Marked(spots)
    p.feed(raw.decode("utf-8", "replace"))
    out = []
    waiting = None
    for chunk in "".join(p.parts).split("\n\n"):
        kept = len(" ".join(MARK.sub("", chunk).split())) >= 2      # as epub_paragraphs does
        for token in chunk.split():
            mark = MARK.search(token)
            inside = mark and build_sync.norm(MARK.sub("", token[:mark.start()]))
            if mark and not inside:
                waiting = int(mark[1])
            word = MARK.sub("", token)
            if kept and build_sync.norm(word):
                out.append((word, waiting))
                waiting = None
            if inside:
                waiting = int(mark[1])
    return out


def fill(words, spans):
    """The second each word of a page is heard at, from [(word, clip or None)].

    spans: the (begin, end) of each clip, or None if nobody reads it. Words without
    a clip of their own share the time of the clip before them by their letters.
    None for a word that is not read, or that stands before the first clip."""
    times = [None] * len(words)
    i = 0
    while i < len(words):
        n = words[i][1]
        j = i + 1
        while j < len(words) and words[j][1] is None:
            j += 1
        if n is not None and spans[n]:
            begin, end = spans[n]
            length = [len(w) + 1 for w, _n in words[i:j]]
            total, done = sum(length), 0
            for k in range(i, j):
                times[k] = begin + max(0.0, end - begin) * done / total
                done += length[k - i]
        i = j
    return times


def duration(zf, name):
    """The length of an audio file inside the EPUB."""
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "a" + posixpath.splitext(name)[1])
        with zf.open(name) as src, open(path, "wb") as dst:
            while True:
                block = src.read(1 << 20)
                if not block:
                    break
                dst.write(block)
        return build_sync.audio_duration(path)


def starts(lengths, whole=None):
    """Where each piece of audio begins in the whole audiobook."""
    total = sum(lengths)
    if whole and abs(total - whole) > max(5.0, 0.002 * whole):
        raise NotReadAlong("the audio in the Storyteller book is %.0f s long, the audiobook %.0f s: "
                           "they are not the same recording" % (total, whole))
    stretch = whole / total if whole and len(lengths) > 1 else 1.0
    out, at = [], 0.0
    for length in lengths:
        out.append(at * stretch)
        at += length
    return out


def read_along(path, whole=None):
    """(words, times) of an EPUB with media overlays, on the audiobook's time line."""
    with zipfile.ZipFile(path) as zf:
        pages, audio = package(zf)
        overlays = {}
        for smil in dict.fromkeys(s for _p, s in pages if s):
            for page, spots in clips(zf, smil).items():
                overlays.setdefault(page, {}).update(spots)
        used = {c[0] for spots in overlays.values() for cs in spots.values() for c in cs}
        if not used:
            raise NotReadAlong("%s has no narration in it (no media overlays)" % os.path.basename(path))
        lost = used - set(audio)
        if lost:
            raise NotReadAlong("audio is missing from the book: " + ", ".join(sorted(lost)[:3]))
        offset = {audio[0]: 0.0}
        if len(audio) > 1 or whole:
            offset = dict(zip(audio, starts([duration(zf, n) for n in audio], whole)))
        words, times = [], []
        for page, _smil in pages:
            spots, spans = {}, []
            for fragment, cs in overlays.get(page, {}).items():
                # a sentence cut in two by the end of a piece has a clip in each
                spots[fragment] = len(spans)
                spans.append((min(offset[a] + b for a, b, _e in cs),
                              max(offset[a] + e for a, _b, e in cs)) if cs else None)
            try:
                raw = zf.read(page)
            except KeyError:
                continue
            here = marked_words(raw, spots)
            words.extend(w for w, _n in here)
            times.extend(fill(here, spans))
    return words, times


def in_order(times):
    """The same times without those that are out of order, such as a list of names
    at the end of the book that was matched to its beginning: what stays is the
    longest run that never goes back."""
    tails, at, before = [], [], {}
    for i, t in enumerate(times):
        if t is None:
            continue
        k = bisect.bisect_right(tails, t)
        before[i] = at[k - 1] if k else None
        tails[k:k + 1] = [t]
        at[k:k + 1] = [i]
    keep = set()
    i = at[-1] if at else None
    while i is not None:
        keep.add(i)
        i = before[i]
    return [t if i in keep else None for i, t in enumerate(times)]


def settle(times):
    """Every word gets a time: one without takes that of the word before it."""
    last = next((t for t in times if t is not None), 0.0)
    out = []
    for t in times:
        last = last if t is None else t
        out.append(last)
    return out


def for_book(words, spoken, times):
    """Times for the words of the plain EPUB, and how many were found."""
    times = in_order(times)
    if words == spoken:
        return settle(times), sum(t is not None for t in times)
    heard = [(w, t, t) for w, t in zip(spoken, times) if t is not None]
    return build_sync.align(words, heard)


def convert(aligned, epub, audio=None, outdir=None, stem=None, note="Storyteller"):
    """Writes the timing files; returns (path without ending, words, share timed)."""
    whole = build_sync.audio_duration(audio) if audio else None
    spoken, times = read_along(aligned, whole)
    words = build_sync.book_words(build_sync.epub_paragraphs(epub))
    heard, found = for_book(words, spoken, times)
    share = found / max(1, len(words))
    if share < 0.5:
        raise NotReadAlong("only %.0f %% of the words of %s are in the Storyteller book: "
                           "is it the same edition?" % (100 * share, os.path.basename(epub)))
    stem = stem or os.path.splitext(os.path.basename(epub))[0]
    outdir = outdir or os.path.dirname(os.path.abspath(epub))
    os.makedirs(outdir, exist_ok=True)
    build_sync.write_outputs(outdir, stem, words, heard, {
        "words total": len(words),
        "words timed": "%d (%.2f%%)" % (found, 100 * share),
        "timed by": note,
    })
    return os.path.join(outdir, stem), len(words), share


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("aligned", help="the EPUB from Storyteller, with the narration in it")
    ap.add_argument("epub", help="the plain EPUB that is on the Kindle")
    ap.add_argument("audio", nargs="?", help="the audiobook, if it is one file")
    ap.add_argument("-o", "--out", help="folder for the output (default: the plain EPUB's folder)")
    ap.add_argument("--stem", help="name of the output files (default: the plain EPUB's name)")
    args = ap.parse_args(argv)
    try:
        base, count, share = convert(args.aligned, args.epub, args.audio, args.out, args.stem)
    except (NotReadAlong, OSError, zipfile.BadZipFile, ET.ParseError, subprocess.CalledProcessError) as e:
        ap.exit(1, "from_storyteller: %s\n" % e)
    print("%s: %d words, %.2f%% timed" % (os.path.basename(base), count, 100 * share))
    print("Copy these two files to koreader/settings/coreader/ on the Kindle:")
    for ext in (".words.txt", ".words.bin"):
        print("  " + base + ext)


if __name__ == "__main__":
    main()
