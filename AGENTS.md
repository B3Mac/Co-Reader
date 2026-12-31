# For AI assistants

This file is for an AI agent (Claude Code, Cursor, Codex, …) that somebody points at this repository
to get the app running, make timing files, or change the code. People: [docs/GUIDE.md](docs/GUIDE.md)
says the same in steps.

## What this is

Two KOReader plugins and three small ARM programs that make a jailbroken Kindle play an audiobook and
underline the sentence being read. Everything runs on the Kindle. The work *before* that, making the
timing file, runs on the user's computer.

```
EPUB + audiobook ──(computer, once per book)──▶ NAME.words.txt + NAME.words.bin
                                                        │
NAME.epub, NAME.m4b, NAME.words.* ──(USB or SSH)──▶ Kindle ──▶ KOReader + these plugins
```

## Rules that protect the user

1. **Never set the Kindle's own volume** (`lipc-set-prop com.lab126.audiomgrd speakerVolume`). It is
   set in steps of 10 % and read in percent, and goes 24 dB above full level: "25" gives 80 %. That
   hurts ears. Volume goes through `coreader_player.sh volume 0-100` only.
2. **Never start, unpause or raise sound while the headphones may be on.** Ask first. Tell the user
   to take them off for the very first Play.
3. **Do not install while audio plays** (`cat /tmp/coreader/status` says `playing`), and restart
   KOReader afterwards. Move what you replace out of the way instead of deleting it.
4. Audiobookshelf passwords and keys: the user types them on the Kindle. Do not ask for them.
5. Do not remove copy protection, and do not jailbreak for the user: point to kindlemodding.org.

## What only the user can do

Jailbreak and install KOReader, supply EPUB and audiobook (no DRM, same edition), plug in the cable
or give SSH access, pair headphones, sign in to Audiobookshelf. Ask for: the Kindle's model and
firmware, both files, whether the Kindle is reached by USB or SSH, the book's language.

## Build and test

```sh
make test    # luajit ffmpeg curl gcc, gawk or busybox, python3
make dist    # also gcc-arm-linux-gnueabihf libc6-dev-armhf-cross git make xz; writes dist/immersive-reader-kindle.zip
```

Debian or Ubuntu: `sudo apt-get install -y git make gcc xz-utils luajit ffmpeg curl gawk busybox python3
gcc-arm-linux-gnueabihf libc6-dev-armhf-cross`. There is no cross build on macOS: use a Linux
container, the zip from Releases, or the artifact of the "build" workflow. `make dist` clones a
pinned FFmpeg and takes a few minutes the first time.

The zip is unpacked at the top of the Kindle's storage (`/mnt/us` over SSH, the drive's root over
USB). Nothing else has to be configured.

## The timing file: the part that needs care

Without it the audio plays but nothing is underlined. Per book there are two files:

| File | Format |
|---|---|
| `NAME.words.txt` | UTF-8, one word per line, `\n`. The words of the book **in reading order**, as printed, with their punctuation |
| `NAME.words.bin` | one **little-endian uint32 per line** of the other file: **milliseconds** from the start of the audiobook at which that word is heard |

Rules: as many numbers as lines; times never decrease; no empty lines; no spaces inside a line; the
whole audiobook is one time line, also when it is cut into parts. A word that is not in the audio
takes the time of the word before it.

How the plugin uses them (`coreader_text.lua`, `main.lua`): it joins all words, keeps only ASCII
letters and digits in lower case, does the same with the text of the page on the screen, and finds
the page in the book by that. So the words must come from **the same EPUB** that is on the Kindle.
A sentence ends at a word that ends in `.`, `!`, `?` or `…`, closing quotes and brackets aside, so
**keep the punctuation**: without it nothing is split into sentences.

**Make them** with the tool here. It needs `ffmpeg`, `ffprobe`, and either `stalign` (Storyteller's
aligner; preferred, and taken by itself if it is in `PATH`) or `whisper-cli` (whisper.cpp):

```sh
bin/coreader-build "NAME.epub" "NAME.m4b"              # English
bin/coreader-build "NAME.epub" "NAME.m4b" --lang de    # another language
bin/coreader-build "NAME.epub" "NAME.m4b" --engine whisper
```

- `stalign`: one file to download for Linux x64, the command with its checksum is in
  [docs/GUIDE.md](docs/GUIDE.md#3-make-the-timing-file), step a. There are builds for Linux arm64 and
  Windows as well (`stalign-linux-arm64`, `stalign.exe`, same address; not tried here), none for macOS.
  Do not use the npm package `@storyteller-platform/align` 0.2.16 on Linux: it wants Node 24, and
  two versions of `onnxruntime-node` get in each other's way. The model (about 190 MB) comes from gitlab.com.
- `whisper-cli`: `brew install whisper-cpp` on macOS; on Linux it is built from source, same step. Its
  model (141 MB) comes from huggingface.co. Without access to that, put `ggml-base.en.bin` into
  `~/.cache/coreader/` (macOS: `~/Library/Caches/coreader/`) by hand.
- It works in pieces of 30 (whisper 20) minutes and keeps what it heard in each, so it can be stopped
  and run again. For a long book run it in the background and look at its output. `stalign`
  listens with about one processor core and 500 MB of memory. Matching comes last, in one go that cannot
  be resumed: 8 minutes and 4 GB of memory for a book of 53 hours, seconds for a short one. Free space
  needed: twice the audiobook. A small NAS is the wrong place for it.
- The last line has the share of words matched. Above 90 % is good. If it is low: wrong language,
  another edition, or an abridged book.

**Check them** before copying:

```sh
tools/check_timing.py "NAME.words.txt" "NAME.epub" --at 600
```

It ends with 0 if the files are sound, and prints the words heard at that second. Compare that with
the audio: `ffmpeg -ss 600 -t 10 -i NAME.m4b /tmp/ten-seconds.wav`.

**Other sources.** An EPUB 3 with media overlays, such as a finished book from a Storyteller server:
`tools/from_storyteller.py ALIGNED.epub NAME.epub NAME.m4b`. The second is the plain EPUB that is on the
Kindle; the audiobook may be left out if it was not cut up. BookBridge: `tools/from_bookbridge.py`.
Anything else that gives a time per word (WhisperX, Montreal Forced Aligner): take the words with
`build_sync.book_words(build_sync.epub_paragraphs(epub))`, a time for each with
`build_sync.align(words, [(spoken, start, end), …])`, and write both files with
`build_sync.write_outputs(folder, NAME, words, times, {})`.

## Where files go on the Kindle

`NAME` is the EPUB's file name without `.epub`, and is the same everywhere. It is the only thing that
ties the files together.

| What | Path |
|---|---|
| Book | `/mnt/us/Books/NAME.epub` (the library shows this folder) |
| Audiobook | `NAME.m4b` (m4a, mp3, ogg, opus) in `/mnt/us/audiobooks/`, or anywhere up to four levels deep in `/mnt/us` |
| Long audiobook, in parts | `/mnt/us/audiobooks/NAME/` with `NAME.ffconcat`, `p000.m4a`, … from `tools/split-audio.sh`. `p000` must be there |
| Timing | `/mnt/us/koreader/settings/coreader/NAME.words.txt` and `.bin` |
| Audiobookshelf | `/mnt/us/koreader/settings/coreader/audiobookshelf.txt`, written by signing in |

**With Audiobookshelf the user need not copy anything:** put `*.epub`, `*.words.txt` and
`*.words.bin` into the book's folder on the server and have the library scanned; the user then taps
Download in the app (Get books, Audiobookshelf). It names everything alike by itself.

Over about 10 hours, cut the audiobook: the Kindle runs out of memory on the index of a longer file.
The storage is FAT: no `: ? * " < > |` in names, no symlinks, no permissions.

## Is it working?

Over SSH, if there is any (USB has no such view):

```sh
cat /tmp/coreader/status /tmp/coreader/error; tail -40 /mnt/us/koreader/crash.log
```

| Sign | Meaning |
|---|---|
| `error` is `ffmpeg_missing`, `audio_missing`, `part_missing`, `no_headphones`, `no_volume`, `no_sound` | what it says; the list is at the top of `coreader_player.sh` |
| Plays, no underline | timing files missing or named otherwise; run the check above with the EPUB **from the Kindle** |
| Underline early or late by the same amount everywhere | the timing was made from another audio file |
| Clock of the Kindle over the page | opened from KUAL, not from the tile |
| Frozen after a sleep, `luajit` at 100 % | KOReader's `autosuspend` looped: fixed by `coreader_autosleep.lua`, so an older version of these plugins is on the Kindle |

The tile's script is `documents/Immersive Reader.sh`. KOReader loads plugins at start only.

## The code

| Path | What |
|---|---|
| `plugin/coreader.koplugin/main.lua` | finds the word being heard, its page, draws the underline, talks to the player |
| `…/coreader_text.lua`, `coreader_clock.lua` | matching text and time, plain Lua, no KOReader |
| `…/coreader_player.sh` | the sound: ffmpeg → `pcmgain` → the Kindle's GStreamer. busybox `ash`: no bashisms |
| `…/coreader_abs.sh`, `coreader_sync.lua` | Audiobookshelf: requests, and which place wins |
| `…/coreader_ahead.lua` | asks Audiobookshelf for the places of closed books, for the home screen; the book then opens there |
| `…/coreader_heard.lua` | how long was listened on each day on the phone, for the month page |
| `…/coreader_autosleep.lua` | works around a fault in KOReader's own sleep timer |
| `…/coreader_server.lua`, `coreader_get.sh` | signing in, the server's library, downloads (state in `/tmp/coreader/get/state`) |
| `…/coreader_books.lua`, `coreader_bookget.lua`, `coreader_fetch.sh` | "Get books": how Project Gutenberg, the Internet Archive and an own OPDS library are asked and read, and fetching. Only these hosts and the own library are ever asked; add no source of copies that the publishers did not agree to |
| `cut/m4bcut.c` | cuts a long M4B into parts as it is downloaded |
| `plugin/immersive.koplugin/` | home, library, settings, panels. `folyux_*` is from Folyux and `tindle_*` (bookcase, month, drawings, sleeping screen) from Tindle OS, see `ORIGIN.md`. `tindle_library.lua` is the first page, `tindle_head.lua` the hills under a title, `immersive_get.lua` "Get books" |
| `gain/pcmgain.c` | volume and equalizer; can only make sound quieter |
| `launcher/` | the tile; `autostart/` opens the app when the Kindle starts (off until switched on: Settings, Device, or `setup.sh on`) |
| `tools/`, `bin/` | timing files, cutting audio, the zip |

Working on it: made for KOReader v2025.08, Lua 5.1 (LuaJIT). State shared between script and plugin
is in `/tmp/coreader/`. The screen is e-ink: ask only for the region that changed to be refreshed,
and for all of it. `make test` has to pass; add a test for what you change.

Licences: `plugin/immersive.koplugin/` is AGPL-3.0 (from [Folyux](https://github.com/LuffyxChan/folyux)),
the rest MIT. Keep the credits.
