<p align="center"><img src="assets/icon.png" width="160" alt="An open book with a play button and a sound wave"></p>
<h1 align="center">Immersive Reader</h1>
<p align="center">Listen to an audiobook on your Kindle while the page follows the narrator.</p>

![Three e-reader screens: a page with the sentence being read underlined, the player, and the home screen](docs/hero.png)

<p align="center">
  <a href="docs/demo.mp4"><img src="docs/demo.gif" width="400" alt="A page of Alice in Wonderland. The underline moves from sentence to sentence, then a tap opens the player"></a><br>
  <a href="docs/demo.mp4"><b>▶ 20 seconds with sound</b></a>
</p>

## About

**Immersive Reader turns a jailbroken Kindle into a book that reads itself to you.** You bring an
ebook and its audiobook. The Kindle plays the audiobook through Bluetooth headphones and,
as the narrator speaks, underlines the sentence being read and turns the pages. You can
read along, look away and find your place again, or fall asleep and pick up where you
drifted off.

Some Kindles can highlight along with a computer voice (Assistive Reader). With the real
audiobook and its narrator, Amazon offers that only in its phone and tablet apps, not on
e-ink Kindles. Immersive Reader does it on the e-ink screen, with books and audiobooks you already
have, and everything runs on the Kindle itself: no phone, no server, no account. If you do
have an Audiobookshelf server, your place stays the same on the Kindle and on your phone.

**What it is:** two plugins for [KOReader](https://github.com/koreader/koreader), the free
reading app for e-readers. You need a jailbroken Kindle with KOReader on it.

**What it is not:** it does not work on a Kindle that isn't jailbroken, does not come with
books, and does not remove copy protection.

**Where it comes from:** it stands on other projects.

- **The interface is [Folyux](https://github.com/LuffyxChan/folyux) by LuffyxChan**: how the pages,
  panels and settings work. Go and give Folyux a star, and use it if you mostly read, or read manga.
- **The look is [Tindle OS](https://github.com/tejalgoyal2/tindle-os) by tejalgoyal2**: the bookcase, the
  month as a landscape, the drawings and the lettering.
- **The reading along is [aloudsync](https://github.com/baltov/aloudsync) by baltov**, which
  does the hard part: playing on a Kindle and finding the narrator's place in the text.

Immersive Reader puts them together and adds a player you can use without menus, a safer
volume control, an equalizer, a sleep timer, a Bluetooth page and Audiobookshelf.

> [!WARNING]
> **Take your headphones off the first time you press Play.** A Kindle's own
> volume can go far above full level (see [Sound](#sound)). Immersive Reader is built to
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
- **A faint, normal or bold underline,** whichever you like to read with.
- **A bookcase** in place of KOReader's file list: the book you are in on top, with "Listen",
  and the others on their shelves below.
- **Get books on the Kindle itself:** Project Gutenberg, the old books of the Internet Archive, and your
  own Calibre library. See [Get books](#get-books).
- **A simple swipe-up menu** in place of KOReader's: book, light, sound, headphones,
  rotation, underline, exit. All of KOReader's options are still there (see [Use](#use)).
- **A quiet page.** Only the page number, at the bottom left. The time shows when you tap, in
  the corner of the panel, and the Kindle's own clock stays off the page.
- **Your place, everywhere.** With an [Audiobookshelf](https://www.audiobookshelf.org)
  server, stop on your phone and go on with the Kindle, or the other way round.
  Reading on without the audio counts too. See [Audiobookshelf](#audiobookshelf).
- **Books straight from your server.** Browse your Audiobookshelf library on the Kindle and
  fetch a book with one tap: audiobook, EPUB and timing file, whatever is there. You can
  start listening while the rest is on its way.
- **Speed** from 0.8× to 2× without changing the narrator's voice.
- **A tile in the Kindle's library** that opens the home screen.
- Works with the play/pause button on your headphones, and reconnects them when
  the Kindle has dropped them.

## A look around

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/home.png" alt="A book with its progress and the buttons Listen and Read"></td>
    <td width="33%" valign="top"><img src="docs/books.png" alt="Covers in a grid"></td>
    <td width="33%" valign="top"><img src="docs/player.png" alt="The player over the lower half of the page"></td>
  </tr>
  <tr>
    <td valign="top"><b>Home.</b> The book you are in. Listen goes on where you were.</td>
    <td valign="top"><b>Books.</b> Covers or a list. “Audio” marks the books that read along.</td>
    <td valign="top"><b>The player.</b> Tap the middle of the page. It also opens after the sleep timer.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/sound.png" alt="Volume slider and six equalizer faders"></td>
    <td width="33%" valign="top"><img src="docs/headphones.png" alt="Bluetooth switch and a list of headphones"></td>
    <td width="33%" valign="top"><img src="docs/underline.png" alt="Three thicknesses: faint, normal, bold"></td>
  </tr>
  <tr>
    <td valign="top"><b>Sound.</b> Volume and equalizer, heard as you move them.</td>
    <td valign="top"><b>Headphones.</b> Connect or pair without leaving the book.</td>
    <td valign="top"><b>Underline.</b> Faint, normal or bold.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><img src="docs/book.png" alt="Page slider, contents, find, notes, text, settings"></td>
    <td width="33%" valign="top"><img src="docs/light.png" alt="Brightness and warmth sliders"></td>
    <td width="33%" valign="top"><img src="docs/rotate.png" alt="Four orientations, one or two columns"></td>
  </tr>
  <tr>
    <td valign="top"><b>Book.</b> Swipe up. Pages, contents, search, notes, text size.</td>
    <td valign="top"><b>Light.</b> Brightness, warmth and night mode.</td>
    <td valign="top"><b>Rotate.</b> Any way up, one or two columns.</td>
  </tr>
</table>

<img src="docs/tile.png" width="150" align="right" alt="The Immersive Reader tile">

**In your library.** Immersive Reader puts this tile next to your books. It opens the home
screen, where Listen goes on with the book you were in.

The pictures and the video are from the real app, running in KOReader on a computer at the
resolution of a Paperwhite 11th generation. The frames are drawn.

<br clear="right">

## What you need

- A jailbroken Kindle with Bluetooth audio and
  [KOReader](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices).
  Tested on a Paperwhite 11th generation, firmware 5.18.5.0.1, KOReader
  v2025.08-125. aloudsync was tested on the same model with firmware 5.19.2.
- For the library tile:
  [scriptlet support](https://kindlemodding.org/kindle-dev/scriptlets.html).
- Bluetooth headphones. Pair them in the Kindle's settings, or in the headphones tab.
- The book as an EPUB and the audiobook, of the same edition and without DRM.

## Install

**Step by step, from a bare Kindle to listening: [docs/GUIDE.md](docs/GUIDE.md).** Or let an AI
assistant do the computer part: point it at this repository, [AGENTS.md](AGENTS.md) is written for
it. In short:

1. Download `immersive-reader-kindle.zip` from the [Releases](../../releases) page, or
   build it yourself (see [Development](#development)).
2. Close KOReader. Connect the Kindle to a computer and unzip the file at the top
   level of its storage, the folder that holds `documents`.
3. Copy the audiobook to `audiobooks` on the Kindle and give it the same name as
   the EPUB: `The Book.epub` goes with `The Book.m4b`. If it is longer than about
   10 hours, [cut it into parts](#long-audiobooks) first. With Audiobookshelf, skip this and
   [fetch it on the Kindle](#books-from-the-server).
4. Copy the book's timing files to `koreader/settings/coreader` (see below).
5. Put the EPUB in a folder named `Books` on the Kindle and tap the **Immersive Reader** tile
   in your library.

Coming from aloudsync? Remove `koreader/plugins/aloudsync.koplugin` first, as the
two would both answer your taps, and move your timing files from
`koreader/settings/aloudsync` to `koreader/settings/coreader`.

### Timing files

They say when each word of the book is heard. Without them the audiobook plays,
but the page does not follow. You make them once per book.

**From the audiobook.** Your own computer listens to the narrator and works out when each word of
the EPUB is heard:

```sh
bin/coreader-build "The Book.epub" "The Book.m4b"
```

The listening is done by the aligner of [Storyteller](https://storyteller-platform.dev), or by
[whisper.cpp](https://github.com/ggml-org/whisper.cpp) if you have that instead. Storyteller's was
several times quicker in our test, and closer: sentences start within 0.1 s. [The
guide](docs/GUIDE.md#3-make-the-timing-file) says how to get either, in one command. It writes
`The Book.words.txt` and `The Book.words.bin` next to the EPUB, and a report. Above 90 % of words
found, the page follows well. Much less usually means that the EPUB and the audiobook are different
editions. For other languages add, for example, `--lang de`. `tools/check_timing.py` checks the
result. The format is two simple files, described in
[AGENTS.md](AGENTS.md#the-timing-file-the-part-that-needs-care), so other tools can make them too.

**From Storyteller.** If you run Storyteller already, its finished books have the times in them.
This takes seconds:

```sh
tools/from_storyteller.py "The Book (from Storyteller).epub" "The Book.epub" "The Book.m4b"
```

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
always be there. The others can be added as you go; Immersive Reader says so when it comes to one
that is missing.

## Use

| Do this | To get |
|---|---|
| Tap the middle of the page | Pause, and the player |
| Tap the left or right side | Previous or next page |
| Hold a word, "Play from here" | The audio from that word |
| Swipe up from the bottom | Book, light, sound, headphones, rotate, underline, exit |
| Tap the top | Light, night mode, Wi-Fi and the settings |

- **Settings** has the everyday ones on a few pages, and a search. KOReader's other options are
  under "More options" of the same page.
- **Settings, Listening** has Audiobookshelf, following the voice, and how the sentence is
  shown: underlined, on grey, or not at all.
- **Headphones** has the Kindle's Bluetooth switch, connects headphones it knows and pairs
  new ones. If the headphones go, the book pauses.
- **Open it from its tile.** The tile also switches off the Kindle's status bar, which would
  paint its clock over the page with some versions of KOReader, and brings it back on exit.
- **The sleep timer** goes back to 15 minutes each time you open a book.
- **Exit** pauses the audio and keeps your place, also when the Kindle is restarted.
- **Play** goes on from your place, whatever page is showing. "Play this page" starts at the
  page you see.

## Audiobookshelf

Optional. Immersive Reader keeps your place the same on the Kindle and on your
[Audiobookshelf](https://www.audiobookshelf.org) server, and so in its apps.

<img src="docs/sync.png" width="300" align="right" alt="The player, in step with Audiobookshelf">

- **You listened on your phone:** the Kindle goes to that place, when the book is opened,
  when the Kindle wakes up, and before every Play. "Back to…" undoes it.
- **You listened on the Kindle:** the server is told about once a minute, on every pause,
  when the sleep timer ends, on Exit and when the Kindle goes to sleep.
- **You read on without the audio:** the audiobook moves along. Leafing about does not
  count: a page has to be open for 12 seconds, and somewhere else in the book three pages
  in a row.
- **Both have moved:** what you are listening to counts, otherwise the place further on in the
  book. "Back to…" undoes that. If the two have never met before, the player shows both places
  and you choose.
- **All in the background:** nothing opens or pops up. How it stands is one line in the player.
- **A few seconds apart is the same place.** Tools such as BookBridge move the server's place a
  little after every save.
- **No Wi-Fi:** the place is kept and sent later.

### Setting it up

1. Open the book. The player has the button "Sign in to Audiobookshelf"; it is also in
   Settings, Listening. Type the address of your server, such as `http://192.168.1.10:13378`,
   and the name and password you listen with.
2. That is all. The book is found by its title and length. If there is a doubt, choose it in
   the same menu.

### Books from the server

In **Get books**, tap "Audiobookshelf". There is what you are listening to, what is new, and all of
the library, with a search. "Download" brings

- the **audiobook**. A long M4B is cut into parts of half an hour while it comes, because the
  Kindle can't open one of 20 or 50 hours. The part you are at comes first, so you can start
  after a minute or two. If Wi-Fi goes, it goes on by itself later;
- the **EPUB**, if the book has one on the server. If the book is on the Kindle already, that
  one is used;
- the **timing files**, if they lie next to the audiobook on the server, under any name that ends
  in `.words.txt` and `.words.bin`. Put them there once and every Kindle gets them.

It downloads as long as the app is open, also while you read or listen. The account needs the
permission to download. "Remove the audiobook from the Kindle" makes room again; your place stays.

Name and password are not kept. Immersive Reader makes an API key named "Immersive Reader" and keeps that
(an account that may not make keys uses the token Audiobookshelf gives it). The key is plain
text on the Kindle, where anyone who connects it to a computer can read it, so an account that
is no administrator is the better choice. A key can be deleted in Audiobookshelf at any time,
under Settings, API Keys.

You can also make a key there yourself (Audiobookshelf 2.26 or later) and put it on the Kindle
in the text file `koreader/settings/coreader/audiobookshelf.txt`:

```
server = http://192.168.1.10:13378
key = the key you made
```

With an `http://` address the password and the key travel unencrypted, so use that at home only. An
`https://` address needs a certificate that browsers accept. The audiobook on the Kindle has to
be the same recording as the one on the server. Tested with Audiobookshelf 2.36.1.

<br clear="right">

## Get books

The tab **Get books** has shelves to look through and a field to search in. Tap a book, then
"Get it", and it stands in the bookcase under "To read", without a computer.

| From | What is there |
|---|---|
| [Project Gutenberg](https://www.gutenberg.org) | More than 75,000 books that are out of copyright in the United States, carefully made |
| [Internet Archive](https://archive.org) | Old books that somebody scanned. Only those from more than 95 years ago are shown. A machine read the letters, so expect some wrong ones |
| Your library | Your own books on [Calibre-Web](https://github.com/janeczku/calibre-web) or Calibre's own server. Tap "Your library" and type its address (such as `http://192.168.1.10:8083`), your name and your password |
| Audiobookshelf | See [above](#books-from-the-server) |

The books go into `Books` on the Kindle. In other countries copyright can last longer than in the United
States, so check what holds for you. The password of your own library is kept as plain text on the Kindle, in
`koreader/settings/coreader/library.txt`, because these servers have no other way in; an account that may
only read is the better choice. "Forget it" in the same window deletes it.

## Sound

The Kindle's own volume is a poor control, so Immersive Reader does not use it as one.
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

Immersive Reader holds the Kindle at 20 % while it plays and does the volume itself, in a
small program (`gain/pcmgain.c`) that sits before the Kindle's mixer:

- 100 is the Kindle's 20 %, 50 is half as loud, 0 is silent.
- It can only make sound quieter. A boost in the equalizer never makes any frequency
  louder than volume 100 is without it.
- If the Kindle does not confirm its 20 %, or the program is missing, nothing plays.
- Every start begins with a moment of silence, because the Kindle's mixer starts new
  sound at full level.

The Kindle's Bluetooth drops the headphones 20 minutes after they connected unless its own
player says that it is playing. Immersive Reader says so in its place, for as long as it plays.

Other Kindles may have other levels. Please
[say so](../../issues) if yours sounds different.

## Limits

- Following needs a reflowable book (EPUB, FB2), not a PDF, and text in Latin letters.
- Audiobookshelf gets your place, but not how long you listened: its statistics do not
  count time on the Kindle.
- The delay inside your headphones is not taken into account, and it differs between
  models.
- Page following was made for one Kindle's timing and checks the place once a second, so the
  underline can trail the voice by up to about a second.

## Remove

Delete these from the Kindle: `koreader/plugins/coreader.koplugin`,
`koreader/plugins/immersive.koplugin`, `koreader/settings/coreader`, `co-reader` and `documents/Immersive Reader.sh`.

## How it works

`coreader_player.sh` runs the chain below. `main.lua` finds the word being heard in the
timing files, and the page that word is on.

```
ffmpeg  →  pcmgain  →  the Kindle's GStreamer (mixersink)  →  Bluetooth
decode,    volume,
speed      equalizer
```

The plugin connects to nothing but your own Audiobookshelf server, and only when you have set
it up (`coreader_abs.sh`, with the rules in `coreader_sync.lua`, and `coreader_get.sh` for
downloads). The sleep timer lives in the player, so it
fires whatever KOReader is doing.

## Development

```sh
make test    # needs luajit, ffmpeg, a C compiler, and gawk or busybox as awk
make dist    # builds dist/immersive-reader-kindle.zip; needs gcc-arm-linux-gnueabihf
```

- `plugin/coreader.koplugin/`: the player. It also works without the other plugin, with
  plainer panels of its own (`coreader_panels.lua`).
- `plugin/immersive.koplugin/`: the home screen, library, settings and panels. The files named
  `folyux_*` come from Folyux, see `ORIGIN.md` there.
- `gain/pcmgain.c`: volume and equalizer. `tests/test_gain.py` measures them.
- `cut/m4bcut.c`: cuts a long M4B while it is being downloaded, without converting it.
- `tools/build-ffmpeg.sh`: a 2 MB audio-only ffmpeg from a pinned version of FFmpeg's
  source.
- `bin/coreader-build`, `tools/build_sync.py`: the timing files. `tools/from_storyteller.py` reads them out of an
  EPUB with narration, `tools/check_timing.py` checks them.
- `tools/package.py`: the zip. It can also include timing files and audiobooks for your
  own use.
- `.github/workflows/build.yml` tests every change and builds the zip. Publishing a
  release adds the zip and FFmpeg's source to it.

## Similar projects

- [Storyteller](https://storyteller-platform.dev): a server that joins ebook and audiobook, with its
  own apps for phones. Its aligner makes the timing files here.
- [audiobook.koplugin](https://github.com/stradichenko/audiobook.koplugin): a KOReader plugin that reads
  any book aloud with a computer voice, also on Kobo, PocketBook and Android, and plays EPUBs made by
  Storyteller.

## Credits and licence

**Design and interface: [Folyux](https://github.com/LuffyxChan/folyux) by LuffyxChan,
AGPL-3.0.** The home screen, the library, the settings and the look come from there. Taken from
commit [`0150340`](https://github.com/LuffyxChan/folyux/commit/015034011708dcfbd8307b19e1002bf887615987)
and changed for listening; its updater, phone upload, manga parts and PIN lock are left out.
Folyux's author has nothing to do with this app, so please report its bugs here, not there.

**The bookcase, the month as a landscape, the sleeping screen, the drawings and the lettering:
[Tindle OS](https://github.com/tejalgoyal2/tindle-os) by tejalgoyal2,** AGPL-3.0, from commit
`ce0ec15`, cut down and fitted to this app (the files `tindle_*`). The fonts are Kaisei Tokumin and Zen Kaku
Gothic New, under the SIL Open Font License. Bugs in here are ours, not theirs.

**Get books: after [KindleFetch](https://github.com/william-spongberg/KindleFetch.koplugin) by
william-spongberg, MIT.** Written anew for this app, with the open sites and your own library only.

**Player and reading along: [aloudsync](https://github.com/baltov/aloudsync) by the aloudsync
authors, MIT.** The first commit here is their code, so the changes can be seen from there.

**Everything runs in [KOReader](https://github.com/koreader/koreader),** AGPL-3.0.

| Part | Licence |
|---|---|
| `plugin/immersive.koplugin/` (interface, from Folyux and Tindle OS) | [AGPL-3.0](plugin/immersive.koplugin/LICENSE) |
| Everything else here, including the player | [MIT](LICENSE) |

The app as a whole, with both parts together, is under the AGPL-3.0.

The release zip contains [FFmpeg](https://ffmpeg.org/) n6.1.1, under the LGPL 2.1 or
later. Its source is attached to each release, and `tools/build-ffmpeg.sh` is how it was
built. The equalizer follows Robert Bristow-Johnson's Audio EQ Cookbook. The text in the
pictures is from *Alice's Adventures in Wonderland*, and the voice in the video is Peter
Yearsley's [recording for LibriVox](https://archive.org/details/alice_wonderland_0711_librivox).
Both are in the public domain.

Not affiliated with Amazon, Audible, KOReader, Folyux, Tindle OS, KindleFetch, Project Gutenberg, the Internet Archive or Audiobookshelf, nor with Microsoft's
reading tool of the same name. Kindle is a trademark of Amazon.
