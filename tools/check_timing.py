#!/usr/bin/env python3
"""Is a timing file sound, and does it fit its book?

    tools/check_timing.py "The Book.words.txt" ["The Book.epub"] [--at SECONDS]

Looks for The Book.words.bin next to it. With the EPUB it also checks that the
words are those of the book. --at prints the words heard at a time, to compare
with your ears. Ends with 0 when all is well, else with 1.
"""
import argparse
import os
import re
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_sync  # noqa: E402


def clock(t):
    return "%d:%02d:%02d" % (t // 3600, t % 3600 // 60, t % 60)


def letters(words):
    """What the plugin compares: ASCII letters and digits, lower case, all else dropped."""
    return re.sub(r"[^a-z0-9]", "", "".join(words).lower())


def problems(txt, epub=None):
    """(words, seconds, [what is wrong])"""
    with open(txt, encoding="utf-8") as f:
        words = f.read().split("\n")
    if words and words[-1] == "":
        words.pop()
    with open(re.sub(r"\.txt$", ".bin", txt), "rb") as f:
        raw = f.read()
    bad = []
    if len(raw) != 4 * len(words):
        bad.append("%d words but %.2f times: every line needs one uint32" % (len(words), len(raw) / 4))
    times = [t / 1000 for t in struct.unpack("<%dI" % (len(raw) // 4), raw[:len(raw) // 4 * 4])]
    back = sum(1 for a, b in zip(times, times[1:]) if b < a)
    if back:
        bad.append("times go back at %d places: they must never decrease" % back)
    if any(not w.strip() or re.search(r"\s", w) for w in words):
        bad.append("a line is empty or has a space in it: one word per line")
    if times and times[-1] < 60:
        bad.append("the last word is heard after %.1f s: are the times in milliseconds?" % times[-1])
    if epub:
        book = letters(build_sync.book_words(build_sync.epub_paragraphs(epub)))
        if letters(words) != book:
            bad.append("the words are not those of the EPUB, in its order")
    return words, times, bad


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("txt", help="NAME.words.txt")
    ap.add_argument("epub", nargs="?")
    ap.add_argument("--at", type=float, metavar="SECONDS")
    args = ap.parse_args(argv)
    words, times, bad = problems(args.txt, args.epub)
    print("%d words, from %s to %s" % (len(words), clock(times[0]), clock(times[-1])) if times else "empty")
    if args.at is not None and times:
        k = max(0, sum(1 for t in times if t <= args.at) - 1)
        print("at %s: … %s [%s] %s …" % (clock(args.at), " ".join(words[max(0, k - 6):k]), words[k], " ".join(words[k + 1:k + 7])))
    for b in bad:
        print("WRONG: " + b)
    if not bad:
        print("ok")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
