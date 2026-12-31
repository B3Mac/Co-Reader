#!/usr/bin/env python3
"""Build a zip to unpack at the top of the Kindle's storage (/mnt/us).

Usage:
    package.py out.zip [--gain pcmgain-armhf] [--ffmpeg ffmpeg-armhf]
                       [--cut m4bcut-armhf] [--book-data DIR ...] [--audio FILE ...]

Contents:
    koreader/plugins/coreader.koplugin/   the player, always
    koreader/plugins/immersive.koplugin/  the home screen and menus, always
    documents/Immersive Reader.sh                the tile in the Kindle's library, always
    co-reader/autostart/                  opens the app when the Kindle starts, once switched on
    co-reader/bin/pcmgain-armhf           with --gain: the volume control
    co-reader/bin/ffmpeg-armhf            with --ffmpeg: the decoder
    co-reader/bin/m4bcut-armhf            with --cut: cuts long audiobooks as they are fetched
    koreader/settings/coreader/NAME.*     with --book-data: every NAME.words.txt and
                                          NAME.words.bin pair (and NAME.report.txt) in DIR
    audiobooks/FILE                       with --audio
"""
import argparse
import base64
import glob
import os
import sys
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
PLUGINS = os.path.join(ROOT, "plugin")
EXECUTABLE = {"coreader_player.sh", "coreader_abs.sh", "coreader_get.sh", "coreader_fetch.sh", "m4bcut-armhf", "ffmpeg-armhf", "pcmgain-armhf", "Immersive Reader.sh"}
STORED = (".m4b", ".m4a", ".mp3", ".ogg", ".opus")


def book_files(data_dir):
    """(path, name in zip) for every book in data_dir; exits if a book is incomplete."""
    stems = {os.path.basename(p)[:-len(".words.txt")]
             for p in glob.glob(os.path.join(data_dir, "*.words.txt"))}
    stems |= {os.path.basename(p)[:-len(".words.bin")]
              for p in glob.glob(os.path.join(data_dir, "*.words.bin"))}
    if not stems:
        sys.exit("no NAME.words.txt / NAME.words.bin in %s" % data_dir)
    out = []
    for stem in sorted(stems):
        for ext, required in (("words.txt", True), ("words.bin", True), ("report.txt", False)):
            path = os.path.join(data_dir, "%s.%s" % (stem, ext))
            if os.path.isfile(path):
                out.append((path, "koreader/settings/coreader/%s.%s" % (stem, ext)))
            elif required:
                sys.exit("%s is missing: a book needs both words files" % path)
    return out


def launcher():
    """The library tile: a script with its cover inside, as the Kindle wants it."""
    with open(os.path.join(ROOT, "assets", "cover.png"), "rb") as f:
        cover = base64.b64encode(f.read()).decode()
    with open(os.path.join(ROOT, "launcher", "Immersive Reader.sh.in"), encoding="utf-8") as f:
        return f.read().replace("@ICON@", cover).encode()


def build(out, ffmpeg=None, book_data=(), audio=(), gain=None, cut=None):
    items = []
    for folder, _dirs, names in sorted(os.walk(PLUGINS)):
        for n in sorted(names):
            path = os.path.join(folder, n)
            items.append((path, "koreader/plugins/" + os.path.relpath(path, PLUGINS)))
    items.append((os.path.join(ROOT, "LICENSE"), "koreader/plugins/coreader.koplugin/LICENSE"))
    for n in ("start.sh", "setup.sh", "immersive.conf"):
        items.append((os.path.join(ROOT, "launcher", "autostart", n), "co-reader/autostart/" + n))
    if gain:
        items.append((gain, "co-reader/bin/pcmgain-armhf"))
    if cut:
        items.append((cut, "co-reader/bin/m4bcut-armhf"))
    if ffmpeg:
        items.append((ffmpeg, "co-reader/bin/ffmpeg-armhf"))
    for d in book_data:
        items.extend(book_files(d))
    for a in audio:
        items.append((a, "audiobooks/" + os.path.basename(a)))
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for path, arc in items:
            info = zipfile.ZipInfo.from_file(path, arc)
            info.external_attr = (0o755 if os.path.basename(arc) in EXECUTABLE else 0o644) << 16
            info.compress_type = zipfile.ZIP_STORED if arc.lower().endswith(STORED) else zipfile.ZIP_DEFLATED
            with open(path, "rb") as src, z.open(info, "w") as dst:
                while True:
                    block = src.read(1 << 20)
                    if not block:
                        break
                    dst.write(block)
        info = zipfile.ZipInfo("documents/Immersive Reader.sh", (2026, 1, 1, 0, 0, 0))
        info.external_attr = 0o755 << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, launcher())
    return [arc for _path, arc in items] + ["documents/Immersive Reader.sh"]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("out")
    ap.add_argument("--gain", help="gain/pcmgain.c built for the Kindle")
    ap.add_argument("--cut", help="cut/m4bcut.c built for the Kindle")
    ap.add_argument("--ffmpeg", help="static ARMv7 hard-float ffmpeg to include")
    ap.add_argument("--book-data", action="append", default=[], help="folder with NAME.words.* files")
    ap.add_argument("--audio", action="append", default=[], help="audiobook file to include")
    args = ap.parse_args(argv)
    for arc in build(args.out, args.ffmpeg, args.book_data, args.audio, args.gain, args.cut):
        print(arc)
    print("%s: %.1f MB" % (args.out, os.path.getsize(args.out) / 1048576))


if __name__ == "__main__":
    main()
