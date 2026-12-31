# Where this comes from

This plugin is based on [Folyux](https://github.com/LuffyxChan/folyux) by LuffyxChan, licensed
under the AGPL-3.0 (see `LICENSE`), at commit `015034011708dcfbd8307b19e1002bf887615987`.

- The files named `folyux_*` and most icons are from Folyux.
- The files named `tindle_*`, the folder `tindle/` and the icons `month.svg` and `clean.svg` are from
  [Tindle OS](https://github.com/tejalgoyal2/tindle-os) by tejalgoyal2, AGPL-3.0, at commit
  `ce0ec15` (2.4.1): the bookcase, the month as a landscape, the sleeping screen, the drawings, the
  lettering and the shape of buttons, chips and panels. They were cut down and
  fitted to this app. Left out: its website and syncing, its updater, its changes to KOReader's core, and
  what switches off KOReader's plugins, Wi-Fi and Bluetooth. The fonts Kaisei Tokumin and
  Zen Kaku Gothic New are under the SIL Open Font License (`tindle/OFL-*.txt`).
- `immersive_get.lua` ("Get books") and the files `coreader_books.lua`, `coreader_bookget.lua` and
  `coreader_fetch.sh` in the other plugin are written anew after the idea of
  [KindleFetch](https://github.com/william-spongberg/KindleFetch.koplugin) by william-spongberg, MIT, at
  commit `1cde7b7`: which open sites there are and how they are asked. Library Genesis and Z-Library are
  left out.
- The files named `immersive_*` are new. They use Folyux's building blocks.

Changed in December 2026 by B3Mac, for listening to audiobooks:

- Home and library are one page: the book you are in with "Listen" and the place in the audiobook, and
  the others on shelves below. Books with audio are marked.
- A Sound page takes the place of the manga page.
- The panels in a book (player, light, sound, headphones, rotation, underline) are new.
- Settings has a page for listening. Everything also runs on KOReader v2025.08.
- Left out: the updater, sending books from a phone, the manga plugins, the PIN lock, and
  Folyux's changes to KOReader itself.

This plugin is under the AGPL-3.0 too.
