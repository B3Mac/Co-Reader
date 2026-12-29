#!/usr/bin/env python3
"""EPUB + audiobook -> when each word of the book is heard.

Usage:
    coreader-build book.epub [audiobook] [-o OUT_DIR] [--lang en] [--engine whisper]

The two files may come in either order. Without the audiobook, the audio file
named like the book (m4b, m4a, mp3, ogg, opus) next to it is taken.

Two programs can listen to the audiobook, both on this computer:
  stalign      the aligner of Storyteller, taken if it is installed: quicker and closer
  whisper-cli  whisper.cpp: its transcript is matched to the book's words, and a
               word that is not found takes the time of the word before
Either needs ffmpeg as well. docs/GUIDE.md says how to get them. The speech model is
downloaded once.

Output in OUT_DIR (default: the EPUB's folder), named after the book, which is
what the plugin looks for:
    NAME.words.txt    the book's words, one per line, as in the book
    NAME.words.bin    one little-endian uint32 per line: milliseconds into the audio
    NAME.report.txt   how much of the book matched the audio
What was heard is kept piece by piece in the cache folder (~/Library/Caches/coreader on
a Mac, ~/.cache/coreader elsewhere), so a stopped run goes on where it stopped.

Copy NAME.words.txt and NAME.words.bin to koreader/settings/coreader/ on the
Kindle, and the audiobook anywhere on it under the book's name.
"""
import argparse
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unicodedata
import urllib.request
import zipfile
from difflib import SequenceMatcher
from html.parser import HTMLParser


# ---------- EPUB ----------
class TextExtract(HTMLParser):
    BLOCK = {"p", "div", "br", "h1", "h2", "h3", "h4", "h5", "h6", "li", "tr", "blockquote"}
    SKIP = {"script", "style"}

    def __init__(self):
        super().__init__()
        self.parts = []
        self.skip = 0

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.skip += 1
        if tag in self.BLOCK:
            self.parts.append("\n\n")

    def handle_endtag(self, tag):
        if tag in self.SKIP and self.skip:
            self.skip -= 1
        if tag in self.BLOCK:
            self.parts.append("\n\n")

    def handle_data(self, data):
        if not self.skip:
            self.parts.append(data)


def opf_spine(zf):
    """The book's content files in reading order, from the OPF spine."""
    opf = next((n for n in zf.namelist() if n.lower().endswith(".opf")), None)
    if opf is None:
        return []
    data = zf.read(opf).decode("utf-8", "replace")
    base = os.path.dirname(opf)
    manifest = {}
    for m in re.finditer(r"<item\b[^>]*>", data, re.I):
        idm = re.search(r'\bid="([^"]+)"', m.group(0))
        href = re.search(r'\bhref="([^"]+)"', m.group(0))
        if idm and href:
            manifest[idm.group(1)] = os.path.join(base, href.group(1)) if base else href.group(1)
    spine = []
    for m in re.finditer(r"<itemref\b[^>]*>", data, re.I):
        idref = re.search(r'\bidref="([^"]+)"', m.group(0))
        if idref and idref.group(1) in manifest:
            spine.append(manifest[idref.group(1)])
    return spine


def epub_paragraphs(path):
    with zipfile.ZipFile(path) as zf:
        spine = opf_spine(zf)
        if not spine:
            spine = sorted(n for n in zf.namelist() if n.lower().endswith((".xhtml", ".html", ".htm")))
        paras = []
        for name in spine:
            try:
                raw = zf.read(name)
            except KeyError:
                continue
            p = TextExtract()
            p.feed(raw.decode("utf-8", "replace"))
            text = re.sub(r"[ \t\r]+", " ", "".join(p.parts))
            for chunk in text.split("\n\n"):
                chunk = " ".join(chunk.split())
                if len(chunk) >= 2:
                    paras.append(chunk)
    return paras


def norm(w):
    """Lower-case letters, digits and straight apostrophes, accents removed."""
    w = unicodedata.normalize("NFKD", w)
    w = "".join(c for c in w if not unicodedata.combining(c))
    return re.sub(r"[^\w']", "", w.lower())


def book_words(paras):
    """The book's words as printed, leaving out tokens with no letters or digits."""
    return [w for p in paras for w in p.split() if norm(w)]


# ---------- audio ----------
def audio_duration(audio):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", audio],
        capture_output=True, text=True, check=True).stdout.strip()
    return float(out)


def transcribe(audio, model, lang, cache_dir, chunk_minutes=20, duration=None):
    """Word-level transcript [(word, start, end)] of the whole audio.

    The audio is done in chunks, each cached as JSON in cache_dir, so a stopped
    run goes on from the last finished chunk."""
    os.makedirs(cache_dir, exist_ok=True)
    if duration is None:
        duration = audio_duration(audio)
    step = chunk_minutes * 60
    words = []
    offset = 0.0
    while offset < duration:
        cache = os.path.join(cache_dir, "chunk_%06d.json" % int(offset))
        if not os.path.exists(cache):
            got = transcribe_chunk(audio, offset, step, lang, model)
            with open(cache + ".tmp", "w", encoding="utf-8") as f:
                json.dump(got, f, ensure_ascii=False)
            os.replace(cache + ".tmp", cache)
        with open(cache, encoding="utf-8") as f:
            words.extend((w, s, e) for w, s, e in json.load(f))
        offset += step
        print("  %.0f of %.0f min, %d words" % (min(offset, duration) / 60, duration / 60, len(words)),
              file=sys.stderr)
    return words


def transcribe_chunk(audio, offset, seconds, lang, model, whisper="whisper-cli"):
    """[[word, start, end]] for `seconds` of audio from `offset`, in audio time."""
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "chunk.wav")
        out = os.path.join(tmp, "chunk")
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", str(offset), "-t", str(seconds),
                        "-i", audio, "-ar", "16000", "-ac", "1", wav], check=True)
        # -ml 1 -sow: one word per segment, split on word boundaries
        # whisper-cli reports its loading on stderr even with -np: shown on failure only
        r = subprocess.run([whisper, "-m", model, "-f", wav, "-l", lang, "-ml", "1", "-sow",
                            "-oj", "-of", out, "-np", "-t", str(min(8, os.cpu_count() or 4))],
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if r.returncode != 0:
            raise RuntimeError("whisper-cli failed (%d):\n%s" % (r.returncode, r.stderr[-2000:]))
        with open(out + ".json", encoding="utf-8") as f:
            return parse_whisper_json(json.load(f), offset)


def parse_whisper_json(data, offset):
    """The spoken words of whisper-cli's JSON, without sound notes such as
    "[MUSIC PLAYING]" or "(sighs)", times moved by `offset` seconds."""
    words = []
    note = None
    for seg in data.get("transcription", []):
        w = seg.get("text", "").strip()
        if not w:
            continue
        if note is None and w[0] in "[(":
            note = "]" if w[0] == "[" else ")"
        if note is not None:
            if w.endswith(note):
                note = None
            continue
        t = seg["offsets"]
        words.append([w, round(t["from"] / 1000 + offset, 3), round(t["to"] / 1000 + offset, 3)])
    return words


# ---------- setup ----------
CACHE_DIR = os.path.join(
    os.path.expanduser("~/Library/Caches") if sys.platform == "darwin"
    else os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "coreader")
MODEL_URL = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-%s.bin"
AUDIO_EXT = (".m4b", ".m4a", ".mp3", ".ogg", ".opus")


class InputError(Exception):
    pass


def find_inputs(paths):
    """(epub, audiobook) from the paths given, in any order; without an
    audiobook, the audio file named like the book in the book's folder."""
    epubs = [p for p in paths if p.lower().endswith(".epub")]
    audios = [p for p in paths if p.lower().endswith(AUDIO_EXT)]
    if len(epubs) != 1 or len(audios) > 1 or len(epubs) + len(audios) != len(paths):
        raise InputError("give one EPUB and, if it is not named like the book, its audiobook")
    epub = epubs[0]
    if audios:
        return epub, audios[0]
    folder = os.path.dirname(os.path.abspath(epub))
    stem = os.path.splitext(os.path.basename(epub))[0].lower()
    for name in sorted(os.listdir(folder)):
        base, ext = os.path.splitext(name)
        if base.lower() == stem and ext.lower() in AUDIO_EXT:
            return epub, os.path.join(os.path.dirname(epub), name)
    raise InputError("no audiobook named like the book next to it: give it as well")


def check_tools(engine="whisper"):
    listener = {"whisper": "whisper-cli", "storyteller": "stalign"}[engine]
    missing = [t for t in (listener, "ffmpeg", "ffprobe") if not shutil.which(t)]
    if missing:
        how = ("install with  brew install whisper-cpp ffmpeg"
               if sys.platform == "darwin" and engine == "whisper" else "see step 3 of docs/GUIDE.md")
        raise InputError("%s not found: %s" % (", ".join(missing), how))


def model_file(name):
    """The whisper.cpp model, downloaded on first use."""
    path = os.path.join(CACHE_DIR, "ggml-%s.bin" % name)
    if os.path.exists(path):
        return path
    os.makedirs(CACHE_DIR, exist_ok=True)
    print("downloading the speech model %s (once)..." % name, file=sys.stderr)
    try:
        urllib.request.urlretrieve(MODEL_URL % name, path + ".part")
    except OSError as e:
        raise InputError("could not download the model %s: %s" % (name, e))
    os.replace(path + ".part", path)
    return path


# ---------- Storyteller ----------
# the languages of its quick model; its other one, mms, knows all and is slow
QUICK = {"ar", "ca", "de", "en", "es", "fo", "fr", "hy", "is", "kk", "mt", "pl", "pt", "ru", "zh", "ja"}


def storyteller_model(lang):
    return "quartznet15x5" if re.split("[-_]", lang.lower())[0] in QUICK else "mms"


def pieces(audio, folder, length=1800):
    """The audiobook in `folder`, cut into pieces of half an hour without converting it.
    What was heard is kept per piece, so a stopped run goes on where it was, and a
    book of 50 hours needs no more memory than a short one."""
    st = os.stat(audio)
    note = "%s\n%d\n%d\n%d\n" % (os.path.abspath(audio), st.st_size, int(st.st_mtime), length)
    done = os.path.join(os.path.dirname(folder), "audio.txt")
    try:
        with open(done, encoding="utf-8") as f:
            if f.read() == note and os.listdir(folder):
                return
    except OSError:
        pass
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    ext = os.path.splitext(audio)[1].lower()
    ext = ".m4a" if ext == ".m4b" else ext
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-i", audio, "-map", "0:a:0", "-map_metadata", "-1",
                    "-c", "copy", "-f", "segment", "-segment_time", str(length), "-reset_timestamps", "1",
                    os.path.join(folder, "p%03d" + ext)], check=True)
    with open(done, "w", encoding="utf-8") as f:
        f.write(note)


def storyteller(epub, audio, lang, model, work):
    """The EPUB with its narration in it, a time for each word, made by Storyteller's aligner."""
    folder = os.path.join(work, "audio")
    pieces(audio, folder)
    aligned = os.path.join(work, "aligned.epub")
    subprocess.run(["stalign", "--ctc", "--model", model, "--language", lang, "--granularity", "word",
                    "--autoupgrade", "--emissions", os.path.join(work, "heard"), "--audiobook", folder,
                    "--epub", epub, "--output", aligned], check=True)
    return aligned


def build_with_storyteller(epub, audio, lang, model, outdir, stem):
    """Writes the timing files; returns (number of words, share timed)."""
    import from_storyteller
    work = os.path.join(CACHE_DIR, stem + ".storyteller")
    os.makedirs(work, exist_ok=True)
    aligned = storyteller(epub, audio, lang, model, work)
    _base, count, share = from_storyteller.convert(
        aligned, epub, audio, outdir, stem, "Storyteller's aligner, " + model)
    shutil.rmtree(work, ignore_errors=True)     # as large as the audiobook
    return count, share


# ---------- alignment ----------
def align(words, asr_words):
    """Time in seconds for every book word, and how many matched the transcript.

    A book word without a match takes the time of the word before it (the
    first ones take the first known time); times never go back."""
    book = [norm(w) for w in words]
    asr = [(norm(w), start) for w, start, _end in asr_words]
    asr = [a for a in asr if a[0]]
    sm = SequenceMatcher(None, [a[0] for a in asr], book, autojunk=False)
    times = [None] * len(book)
    matched = 0
    for a, b, size in sm.get_matching_blocks():
        for k in range(size):
            times[b + k] = asr[a + k][1]
        matched += size
    last = None
    for i, t in enumerate(times):
        if t is not None:
            last = t
        else:
            times[i] = last
    first = next((t for t in times if t is not None), 0.0)
    out = []
    for t in times:
        t = first if t is None else t
        out.append(max(t, out[-1]) if out else t)
    return out, matched


# ---------- output ----------
def write_outputs(outdir, stem, words, times, report):
    base = os.path.join(outdir, stem)
    with open(base + ".words.txt", "w", encoding="utf-8") as f:
        for w in words:
            f.write(w + "\n")
    with open(base + ".words.bin", "wb") as f:
        for t in times:
            f.write(struct.pack("<I", int(round(t * 1000))))
    with open(base + ".report.txt", "w", encoding="utf-8") as f:
        for key, value in report.items():
            f.write("%s: %s\n" % (key, value))


def main(argv=None):
    ap = argparse.ArgumentParser(
        prog="coreader-build", description=__doc__.split("\n\n")[0],
        epilog="Output goes next to the EPUB unless -o is given.")
    ap.add_argument("files", nargs="+", metavar="FILE", help="the EPUB, and its audiobook")
    ap.add_argument("-o", "--out", help="folder for the output (default: the EPUB's folder)")
    ap.add_argument("--stem", help="name of the output files (default: the EPUB's name)")
    ap.add_argument("--engine", choices=("auto", "storyteller", "whisper"), default="auto",
                    help="what listens to the audiobook: Storyteller's aligner (stalign), quicker and "
                         "closer, or whisper.cpp (default: Storyteller's if it is installed)")
    ap.add_argument("--model", help="speech model (default: quartznet15x5 or, for a language it does "
                                    "not know, mms; with whisper.cpp base.en, or base for other languages)")
    ap.add_argument("--lang", default="en", help="language of the audio (default: en)")
    ap.add_argument("--chunk-minutes", type=int, default=20, help="whisper.cpp only")
    args = ap.parse_args(argv)

    engine = args.engine
    if engine == "auto":
        engine = "storyteller" if shutil.which("stalign") else "whisper"
    try:
        epub, audio = find_inputs(args.files)
        if engine == "whisper":
            args.model = args.model or ("base.en" if args.lang == "en" else "base")
            if args.lang != "en" and args.model.endswith(".en"):
                raise InputError("the %s model knows English only: use --model %s"
                                 % (args.model, args.model[:-3]))
        check_tools(engine)
        model = model_file(args.model) if engine == "whisper" else args.model or storyteller_model(args.lang)
    except InputError as e:
        ap.exit(2, "coreader-build: %s\n" % e)

    stem = args.stem or os.path.splitext(os.path.basename(epub))[0]
    outdir = args.out or os.path.dirname(os.path.abspath(epub))
    os.makedirs(outdir, exist_ok=True)
    print("book: %s\naudio: %s" % (epub, audio), file=sys.stderr)
    if engine == "storyteller":
        try:
            count, share = build_with_storyteller(epub, audio, args.lang, model, outdir, stem)
        except subprocess.CalledProcessError as e:
            ap.exit(1, "coreader-build: %s stopped with %d. Run the same command again to go on, "
                       "or try --engine whisper.\n" % (e.cmd[0], e.returncode))
        except ValueError as e:
            ap.exit(1, "coreader-build: %s\n" % e)
        print("%s: %d words, %.2f%% matched" % (stem, count, 100 * share))
    else:
        words = book_words(epub_paragraphs(epub))
        print("book: %d words" % len(words), file=sys.stderr)
        asr = transcribe(audio, model, args.lang, os.path.join(CACHE_DIR, stem + ".asr"),
                         args.chunk_minutes)
        times, matched = align(words, asr)
        pct = 100.0 * matched / max(1, len(words))
        write_outputs(outdir, stem, words, times, {
            "words total": len(words),
            "words matched": "%d (%.2f%%)" % (matched, pct),
            "audio words": len(asr),
            "speech model": "whisper.cpp " + args.model,
        })
        print("%s: %d words, %.2f%% matched" % (stem, len(words), pct))
    print("Copy these two files to koreader/settings/coreader/ on the Kindle:")
    for ext in (".words.txt", ".words.bin"):
        print("  " + os.path.join(outdir, stem + ext))


if __name__ == "__main__":
    main()
