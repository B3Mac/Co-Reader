<p align="center"><img src="assets/icon.png" width="160" alt="An open book with a play button and a sound wave"></p>
<h1 align="center">Co-Reader</h1>
<p align="center">Listen to an audiobook on your Kindle while the page follows the narrator.</p>

![Three e-reader screens: a page with the sentence being read underlined, the player, and the volume with the equalizer](docs/hero.png)

## About

**Co-Reader turns a jailbroken Kindle into a book that reads itself to you.** You bring an
ebook and its audiobook. The Kindle plays the audiobook through Bluetooth headphones and,
as the narrator speaks, underlines the sentence being read and turns the pages. You can
read along, look away and find your place again, or fall asleep and pick up where you
drifted off.

Some Kindles can highlight along with a computer voice (Assistive Reader). With the real
audiobook and its narrator, Amazon offers that only in its phone and tablet apps, not on
e-ink Kindles. Co-Reader does it on the e-ink screen, with books and audiobooks you already
have, and everything runs on the Kindle itself: no phone, no server, no account.

**What it is:** a plugin for [KOReader](https://github.com/koreader/koreader), the free
reading app for e-readers. You need a jailbroken Kindle with KOReader on it.

**What it is not:** it does not work on a Kindle that isn't jailbroken, does not come with
books, and does not remove copy protection.

**Where it comes from:** it is built on
[aloudsync](https://github.com/baltov/aloudsync), which does the hard part, playing on a
Kindle and finding the narrator's place in the text. Co-Reader adds a player you can use
without menus, a safer volume control, an equalizer and a sleep timer.

> [!WARNING]
> **Take your headphones off the first time you press Play.** A Kindle's own
> volume can go far above full level (see [Sound](#sound)). Co-Reader is built to
> stay well below that, but it has been tested on **one** Kindle only, a
> Paperwhite 11th generation. This is a hobby project for jailbroken devices: use
> it at your own risk.

## What it does

- **Read along.** The sentence being read is underlined and the pages turn by
  themselves. Hold a word and choose "Play from here" to start there.
- **One tap.** A tap in the middle of the page pauses and shows the player. One
  tap on Play goes on, from the start of the sentence. The sides of the screen
  still turn pages.
- **Sleep timer, always on.** Every press of Play gives 15 minutes, then it
  pauses. Press Play for 15 more, or pick 30, 45, 60 or off.
- **Volume from silent up,** in small steps that match what you hear.
- **Six-band equalizer:** 100, 250, 630, 1.6k, 4k and 10k Hz, ±12 dB.
- **A simple swipe-up menu** in place of KOReader's: orientation, brightness and
  warmth, sound, exit. The full one is still there (see [Use](#use)).
- **Speed** from 0.8× to 2× without changing the narrator's voice.
- **A tile in the Kindle's library** that opens your book straight away.
- Works with the play/pause button on your headphones, and reconnects them when
  the Kindle has dropped them.

## A look around

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/reading.png" alt="A page with one sentence underlined"></td>
    <td width="33%" valign="top"><img src="docs/player.png" alt="The player over the lower half of the page"></td>
    <td width="33%" valign="top"><img src="docs/sound.png" alt="Volume slider and six equalizer faders"></td>
  </tr>
  <tr>
    <td valign="top"><b>Reading along.</b> The sentence being read is underlined.</td>
    <td valign="top"><b>The player.</b> Tap the middle of the page. It also opens with the book and after the sleep timer.</td>
    <td valign="top"><b>Sound.</b> Swipe up. Volume and equalizer, heard as you move them.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/light.png" alt="Brightness and warmth sliders"></td>
    <td width="33%" valign="top"><img src="docs/orientation.png" alt="Four orientations, one or two columns"></td>
    <td width="33%" valign="top"><img src="docs/exit.png" alt="A button to go back to the Kindle"></td>
  </tr>
  <tr>
    <td valign="top"><b>Light.</b> Brightness and warmth.</td>
    <td valign="top"><b>Orientation.</b> Any way up, one or two columns.</td>
    <td valign="top"><b>Exit.</b> Pauses, keeps your place and goes back to the Kindle.</td>
  </tr>
</table>

<img src="docs/tile.png" width="150" align="right" alt="The Co-Reader tile">

**In your library.** Co-Reader puts this tile next to your books. It opens the book you
read last with the player ready, so it is two taps from the Kindle's home screen to
listening.

The pictures are from KOReader on a computer, at the resolution of a Paperwhite 11th
generation. The frames are drawn.

<br clear="right">

## What you need

- A jailbroken Kindle with Bluetooth audio and
  [KOReader](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices).
  Tested on a Paperwhite 11th generation, firmware 5.18.5.0.1, KOReader
  v2025.08-125. aloudsync was tested on the same model with firmware 5.19.2.
- For the library tile:
  [scriptlet support](https://kindlemodding.org/kindle-dev/scriptlets.html).
- Bluetooth headphones paired with the Kindle.
- The book as an EPUB and the audiobook, of the same edition and without DRM.

## Install

1. Download `co-reader-kindle.zip` from the [Releases](../../releases) page, or
   build it yourself (see [Development](#development)).
2. Close KOReader. Connect the Kindle to a computer and unzip the file at the top
   level of its storage, the folder that holds `documents`.
3. Copy the audiobook to `audiobooks` on the Kindle and give it the same name as
   the EPUB: `The Book.epub` goes with `The Book.m4b`. If it is longer than about
   10 hours, [cut it into parts](#long-audiobooks) first.
4. Copy the book's timing files to `koreader/settings/coreader` (see below).
5. Open the book in KOReader once. From then on the **Co-Reader** tile in your
   library opens it.

Coming from aloudsync? Remove `koreader/plugins/aloudsync.koplugin` first, as the
two would both answer your taps, and move your timing files from
`koreader/settings/aloudsync` to `koreader/settings/coreader`.

### Timing files

They say when each word of the book is heard. Without them the audiobook plays,
but the page does not follow. You make them once per book.

**From the audiobook, on a Mac.** The audiobook is transcribed on your own
computer with [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and matched
to the book's text:

```sh
brew install whisper-cpp ffmpeg
make install                       # puts coreader-build in ~/.local/bin
coreader-build "The Book.epub" "The Book.m4b"
```

This writes `The Book.words.txt` and `The Book.words.bin` next to the EPUB, and a
report. Above 90 % of words found, the page follows well. Much less usually means
that the EPUB and the audiobook are different editions. The speech model (141 MB)
is downloaded once. For other languages add `--model base --lang de`. It should
also work on Linux with `whisper-cli` and `ffmpeg` installed, but that has not been
tried.

**From BookBridge.** If you already run
[BookBridge](https://github.com/cporcellijr/bookbridge) with Audiobookshelf, its
alignment can be used as it is: see `tools/from_bookbridge.py`.

### Long audiobooks

A single file of many hours can be too much for the Kindle's memory: a 53-hour M4B
would not play at all. Cut it into half-hour parts first. The sound is copied, not
converted. This needs `ffmpeg`:

```sh
tools/split-audio.sh "The Book.m4b"
```

Copy the folder it makes to `audiobooks` on the Kindle. The first part, `p000`, must
always be there. The others can be added as you go.

## Use

| Do this | To get |
|---|---|
| Tap the middle of the page | Pause, and the player |
| Tap the left or right side | Previous or next page |
| Hold a word, "Play from here" | The audio from that word |
| Swipe up from the bottom | Orientation, light, sound, exit |
| Tap the top | KOReader's own menu |

- **Font, margins and the rest** are in the top menu, second tab, under "Font,
  margins and all other book settings". "Simple swipe-up menu" below it brings
  KOReader's own bottom menu back.
- **More settings** (following, underline or grey, Wi-Fi off with Bluetooth on, the
  audiobook's path) are in the top menu, tools tab, under "Audiobook (Co-Reader)".
- **The sleep timer** goes back to 15 minutes each time you open a book.
- **Exit** pauses the audio and keeps your place until the Kindle is restarted.

## Sound

The Kindle's own volume is a poor control, so Co-Reader does not use it as one.
These are the levels of a Paperwhite 11th generation, from the table in its mixer:

| Kindle volume | Level | |
|---|---|---|
| 10 % | −34.5 dB | already a normal listening level on many headphones |
| 20 % | −24 dB | |
| 40 % | −6 dB | |
| 50 % | −1 dB | |
| 60 % | **+4 dB** | above full level: louder than the recording, and distorted |
| 80 % | **+14 dB** | |
| 100 % | **+24 dB** | |

There is nothing between silent and 10 %. It is also set in steps of 10 % but read in
percent, so a script that asks for "25" gets 80 %. **Do not set
`com.lab126.audiomgrd speakerVolume` by hand with headphones on.**

Co-Reader holds the Kindle at 20 % while it plays and does the volume itself, in a
small program (`gain/pcmgain.c`) that sits before the Kindle's mixer:

- 100 is the Kindle's 20 %, 50 is half as loud, 0 is silent.
- It can only make sound quieter. A boost in the equalizer never makes any frequency
  louder than volume 100 is without it.
- If the Kindle does not confirm its 20 %, or the program is missing, nothing plays.
- Every start begins with a moment of silence, because the Kindle's mixer starts new
  sound at full level.

Other Kindles may have other levels. Please
[say so](../../issues) if yours sounds different.

## Limits

- Following needs a reflowable book (EPUB, FB2), not a PDF, and text in Latin letters.
- The place is not sent anywhere: a phone or an Audiobookshelf server does not know
  where you stopped.
- The delay inside your headphones is not taken into account, and it differs between
  models.
- Page following was made for one Kindle's timing and checks the place once a second.

## Remove

Delete these from the Kindle: `koreader/plugins/coreader.koplugin`,
`koreader/settings/coreader`, `co-reader` and `documents/Co-Reader.sh`.

## How it works

`coreader_player.sh` runs the chain below. `main.lua` finds the word being heard in the
timing files, and the page that word is on.

```
ffmpeg  →  pcmgain  →  the Kindle's GStreamer (mixersink)  →  Bluetooth
decode,    volume,
speed      equalizer
```

The plugin makes no network connections. The sleep timer lives in the player, so it
fires whatever KOReader is doing.

## Development

```sh
make test    # needs luajit, ffmpeg, a C compiler, and gawk or busybox as awk
make dist    # builds dist/co-reader-kindle.zip; needs gcc-arm-linux-gnueabihf
```

- `plugin/coreader.koplugin/`: the plugin. `coreader_ui.lua` has the sliders and the
  sheet they sit on, `coreader_panels.lua` the player and the swipe-up menu.
- `gain/pcmgain.c`: volume and equalizer. `tests/test_gain.py` measures them.
- `tools/build-ffmpeg.sh`: a 2 MB audio-only ffmpeg from a pinned version of FFmpeg's
  source.
- `tools/package.py`: the zip. It can also include timing files and audiobooks for your
  own use.
- `.github/workflows/build.yml` tests every change and builds the zip. Publishing a
  release adds the zip and FFmpeg's source to it.

## Credits and licence

MIT, see [LICENSE](LICENSE). Built on [aloudsync](https://github.com/baltov/aloudsync)
by the aloudsync authors (MIT): the first commit here is their code, so the changes can be
seen from there.

The release zip contains [FFmpeg](https://ffmpeg.org/) n6.1.1, under the LGPL 2.1 or
later. Its source is attached to each release, and `tools/build-ffmpeg.sh` is how it was
built. The equalizer follows Robert Bristow-Johnson's Audio EQ Cookbook. The text in the
pictures is from *Alice's Adventures in Wonderland*, in the public domain.

Not affiliated with Amazon, Audible, KOReader or Audiobookshelf. Kindle is a trademark of
Amazon.
