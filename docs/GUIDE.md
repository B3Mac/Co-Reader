# From nothing to a book that reads itself

A walk through the whole setup, in order. Plan an hour, most of it waiting. If you would rather
have an AI assistant do it, point it at this repository: [AGENTS.md](../AGENTS.md) is written for
it, and it will ask you for the steps only you can do.

**You end up with three things on the Kindle:** the app, an audiobook, and a small *timing file*
that says when each word of the book is heard. The timing file is what moves the underline and
turns the pages. The app plays without it, but can't follow.

| Step | Where | Time |
|---|---|---|
| [1. Get the Kindle ready](#1-get-the-kindle-ready) | Kindle | depends |
| [2. Install the app](#2-install-the-app) | computer + cable | 5 min |
| [3. Make the timing file](#3-make-the-timing-file) | computer | 5 min + waiting |
| [4. Copy the book over](#4-copy-the-book-over) | cable | 5 min |
| [5. Listen](#5-listen) | Kindle | |
| [6. Audiobookshelf](#6-audiobookshelf-if-you-have-it) (optional) | Kindle | 2 min |

You need: a **jailbroken Kindle** with Bluetooth audio, **Bluetooth headphones**, a computer
(Mac, Linux, or Windows with WSL), the **book as an EPUB** and its **audiobook** as M4B, M4A, MP3,
OGG or OPUS. Both without copy protection, and of the same edition: an abridged audiobook won't
line up with the full book.

## 1. Get the Kindle ready

1. Jailbreak it. Follow [kindlemodding.org](https://kindlemodding.org); it depends on your model
   and firmware, and there is nothing to add here.
2. Install [KOReader](https://github.com/koreader/koreader/wiki/Installation-on-Kindle-devices).
   Open it once to see that it works.
3. Install [scriptlet support](https://kindlemodding.org/kindle-dev/scriptlets.html), so that the
   app gets a tile in your library.
4. Pair your headphones in the Kindle's own settings. You can also do that later, in the app.

## 2. Install the app

1. Download `immersive-reader-kindle.zip` from the [Releases](../../../releases) page. (To build it
   yourself instead, see [the end](#building-the-zip-yourself).)
2. Leave KOReader. Connect the Kindle to the computer with a cable.
3. Unzip the file **at the top level of the Kindle**, the folder that already holds `documents` and
   `koreader`. Say yes to merging folders.

Afterwards these exist on the Kindle:

```
koreader/plugins/coreader.koplugin/     the player
koreader/plugins/immersive.koplugin/    the home screen and menus
co-reader/bin/ffmpeg-armhf              reads the audiobook
co-reader/bin/pcmgain-armhf             volume and equalizer
documents/Immersive Reader.sh           the tile
```

## 3. Make the timing file

This is done once per book, on the computer. The computer listens to the audiobook and works out
when each word of your EPUB is heard. It follows the real narrator, and nothing leaves your computer.

**a. Get the tools.** You need Python 3.8 or later, `ffmpeg`, and one of these two to do the listening:

| | Storyteller's aligner (`stalign`) | whisper.cpp (`whisper-cli`) |
|---|---|---|
| How close, in our test | a sentence starts within 0.1 s | mostly within 0.3 s, at worst 1.4 s |
| 10 hours of audiobook on two processor cores | about 20 minutes | about an hour and a half |
| Ready-made for | Linux, Windows | Mac |

If both are there, Storyteller's is used.

*Linux, and [WSL](https://learn.microsoft.com/windows/wsl/install) on Windows* (213 MB, from
[Storyteller](https://storyteller-platform.dev); the command checks that it is the file we tested):

```sh
sudo apt-get install -y ffmpeg python3 curl && mkdir -p ~/.local/bin && curl -L -o ~/.local/bin/stalign "https://gitlab.com/api/v4/projects/storyteller-platform%2Fstoryteller/packages/generic/stalign/0.2.19/stalign-linux-x64" && echo "05e6abdf44210deddf560acc73a938a6ee0b9e1d35fc6d80ba05aa0621cbd6b4  $HOME/.local/bin/stalign" | sha256sum -c && chmod +x ~/.local/bin/stalign
```

If `stalign` is then not found, open a new terminal: `~/.local/bin` is only looked at if it was
there at login. WSL should work but has not been tried.

*Mac:*

```sh
brew install whisper-cpp ffmpeg
```

<details><summary>whisper.cpp on Linux</summary>

It is built from its source:

```sh
sudo apt-get install -y git cmake g++ ffmpeg python3 && git clone --depth 1 --branch v1.7.6 https://github.com/ggml-org/whisper.cpp ~/whisper.cpp && cmake -S ~/whisper.cpp -B ~/whisper.cpp/build -DCMAKE_BUILD_TYPE=Release && cmake --build ~/whisper.cpp/build -j --target whisper-cli && mkdir -p ~/.local/bin && ln -sf ~/whisper.cpp/build/bin/whisper-cli ~/.local/bin/whisper-cli
```

</details>

**b. Get this repository.** Green "Code" button, "Download ZIP", or `git clone`. Open a terminal in
its folder.

**c. Name both files alike,** for example `The Book.epub` and `The Book.m4b`. The name matters from
here to the end: it is how the app knows what belongs together.

**d. Run it:**

```sh
bin/coreader-build "/path/to/The Book.epub" "/path/to/The Book.m4b"
```

The first run downloads a speech model (about 190 MB, or 141 MB for whisper.cpp; once). It does the
audiobook in pieces and shows how far it is. Stopped halfway? Run the same command again and it goes
on where it was. While it works it needs free space for about twice the size of the audiobook, and for a
very long one (50 hours) about 4 GB of memory.

**e. Look at the result.** Next to the EPUB there are now:

| File | What it is |
|---|---|
| `The Book.words.txt` | the words of the book, one per line |
| `The Book.words.bin` | for each of those lines, when it is heard |
| `The Book.report.txt` | how well it went |

The last line on the screen says how many words matched:

- **above 90 %**: it will follow well.
- **somewhat below**: often a long foreword, notes or an index that nobody reads aloud. Try it.
- **well below that**: the EPUB and the audiobook are different editions or translations, or the
  language is wrong.

For a language other than English add it, for example `--lang de`. Sixteen languages are quick with
Storyteller's aligner; for the others it takes a larger and much slower model by itself.

To be sure, compare a spot with your own ears. This prints the words heard at 10 minutes:

```sh
tools/check_timing.py "/path/to/The Book.words.txt" "/path/to/The Book.epub" --at 600
```

> **Have [Storyteller](https://storyteller-platform.dev) already?** Then the work is done: download
> the finished book from it and run
> `tools/from_storyteller.py "The Book (from Storyteller).epub" "The Book.epub" "The Book.m4b"`.
> The second is the plain EPUB that goes on the Kindle. It takes seconds. Any other EPUB with
> read-along narration ("media overlays") works the same way.
>
> **Have [BookBridge](https://github.com/cporcellijr/bookbridge)?** It has done this work for your
> Audiobookshelf library too. `tools/from_bookbridge.py` turns its alignment into the same two files;
> the command is at the top of that file.

## 4. Copy the book over

**With an Audiobookshelf server there is nothing to copy.** Put the EPUB and the two timing files
into the book's folder on the server, next to the audiobook, and let Audiobookshelf scan the
library. On the Kindle, sign in (step 6), tap **Get books**, then "Audiobookshelf", choose the book and
"Download". Long audiobooks are cut on the way. Then go on with step 5. Without a server:

1. **Longer than about 10 hours?** Cut the audiobook into parts first, or the Kindle runs out of
   memory. Nothing is converted, so it is quick:

   ```sh
   tools/split-audio.sh "/path/to/The Book.m4b"
   ```

   This makes a folder `The Book` with `p000`, `p001`, … in it. The timing file stays as it is.
2. With the Kindle on the cable, copy:

   | This | Into this folder on the Kindle |
   |---|---|
   | `The Book.epub` | `Books` (make it, at the top level) |
   | `The Book.m4b`, or the folder `The Book` with the parts | `audiobooks` (make it, at the top level) |
   | `The Book.words.txt` and `The Book.words.bin` | `koreader/settings/coreader` |

3. Eject the Kindle properly before you pull the cable.

If space is short, copy only some of the parts. `p000` must always be there; the others can follow.

## 5. Listen

**Leave the headphones off your ears for the first Play.** Then:

1. Tap the **Immersive Reader** tile in your library, then the lines at the top right for all books. Yours
   should say "Audio".
   If it doesn't, the timing files are in the wrong folder or have another name than the EPUB.
2. Open the book. The player comes up. Turn the volume low, tap **Play**, and put the headphones on.
3. After a few seconds the first sentence is underlined. Tap the middle of the page to pause, swipe
   up for sound, headphones, light and the thickness of the underline.

| If | Then |
|---|---|
| "The headphones are not connected" | Swipe up, Headphones, and connect them there |
| It plays, but nothing is underlined | The book doesn't say "Audio" in the library: see 1. |
| The underline is a page off | Hold a word that you hear, "Play from here". Off by the same amount everywhere? The audiobook on the Kindle is not the file the timing was made from |
| "This part of the audiobook is not on the Kindle" | Copy the next `p…` files |
| "No sound came out" | Tap Play again; else switch Bluetooth off and on in Headphones |

## 6. Audiobookshelf, if you have it

Open the book, tap "Sign in to Audiobookshelf" in the player, and type your server's address
(`http://192.168.1.10:13378`), name and password. From then on the Kindle and your phone keep the
same place, in the background. Without a book, sign in under **Get books**, "Audiobookshelf";
that is also where you fetch books from the server. What it does exactly is in the [README](../README.md#audiobookshelf).

## Building the zip yourself

On Linux (or WSL, or in a container), from the repository's folder:

```sh
sudo apt-get install -y git make gcc xz-utils luajit ffmpeg gawk busybox python3 gcc-arm-linux-gnueabihf libc6-dev-armhf-cross && make test && make dist
```

`make dist` compiles the volume control and a small FFmpeg for the Kindle and writes
`dist/immersive-reader-kindle.zip`. On a Mac, let GitHub do it: fork the repository, and the "build"
workflow under Actions leaves the zip as an artifact.
