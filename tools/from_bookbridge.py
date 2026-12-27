#!/usr/bin/env python3
"""Timing files from BookBridge, for those who already run it.

BookBridge (https://github.com/cporcellijr/bookbridge) lines up the books and
audiobooks of an Audiobookshelf library. Its alignment already says when each
word is heard, so there is no need to transcribe the audiobook again. This reads
it, inside the BookBridge container, and changes nothing there:

    docker exec -i bookbridge python3 - ITEM_ID EPUB NAME \\
        < tools/from_bookbridge.py > timing.tar

ITEM_ID is the audiobook's id in Audiobookshelf (it is in the page's address),
EPUB the book's path inside the container, and NAME the EPUB's file name on the
Kindle without ".epub". The tar holds NAME.words.txt and NAME.words.bin.

Tried with BookBridge 7.18.0; it leans on that version's database.
"""
import bisect
import io
import json
import logging
import re
import sqlite3
import struct
import sys
import tarfile
import zlib

LETTER = re.compile(r"[A-Za-z0-9]")
NEAR = 20   # seconds: between anchors this close a word's time is worked out


def word_times(text, anchors):
    """The words of the text and the second each is heard at.

    anchors: (character position, second) pairs in order. Returns the words,
    their times, which never go back, and how many had an anchor of their own.
    """
    chars = [c for c, _t in anchors]
    times = [t for _c, t in anchors]
    words, heard, direct, last = [], [], 0, 0.0
    for m in re.finditer(r"\S+", text):
        if not LETTER.search(m.group()):
            continue
        first = bisect.bisect_left(chars, m.start())
        if first < len(chars) and chars[first] < m.end():
            t = times[first]
            direct += 1
        elif first == 0:
            t = times[0]
        else:
            i = first - 1
            t = times[i]
            if first < len(chars) and times[first] - t < NEAR:
                t += (times[first] - t) * (m.start() - chars[i]) / (chars[first] - chars[i])
        last = max(last, t)
        words.append(m.group())
        heard.append(last)
    return words, heard, direct


def timing_tar(name, words, heard, out):
    files = ((name + ".words.txt", ("\n".join(words) + "\n").encode()),
             (name + ".words.bin", b"".join(struct.pack("<I", int(round(t * 1000))) for t in heard)))
    with tarfile.open(fileobj=out, mode="w|") as tar:
        for file_name, data in files:
            info = tarfile.TarInfo(file_name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    item, epub, name = argv
    sys.path.insert(0, "/app")
    logging.disable(logging.CRITICAL)
    import pathlib
    import tempfile
    from src.utils.ebook_utils import EbookParser
    db = sqlite3.connect("file:/data/database.db?mode=ro", uri=True)
    row = db.execute("select alignment_map_json, total_chars from book_alignments where abs_id = ?",
                     (item,)).fetchone()
    if not row:
        sys.exit("BookBridge has no alignment for %s" % item)
    anchors = [(a["char"], a["ts"]) for a in json.loads(zlib.decompress(row[0]))]
    with tempfile.TemporaryDirectory() as cache:
        text, _map = EbookParser("/books", epub_cache_dir=pathlib.Path(cache)).extract_text_and_map(epub)
    if len(text) != row[1]:
        sys.exit("this EPUB is not the one that was aligned: %d characters, not %d" % (len(text), row[1]))
    words, heard, direct = word_times(text, anchors)
    print("%d words, %.1f %% timed directly" % (len(words), 100.0 * direct / len(words)), file=sys.stderr)
    timing_tar(name, words, heard, sys.stdout.buffer)


if __name__ == "__main__":
    main(sys.argv[1:])
