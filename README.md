# PRS-T1 dual boot: KOReader + Sony Reader from the microSD

[Español](README.es.md)

Turn your **Sony PRS-T1** (2011) into a modern e-reader without losing anything. When you turn it on with the
microSD inside, a menu lets you choose:

![boot menu](docs/img/menu-en.png)

- **‹ KOReader**: EPUB, PDF, CBZ, FB2 and MOBI, dictionaries, Wi-Fi, wireless transfers from Calibre, Goodreads sync
  (ShelfSync), a home screen with shelves, MP3 music and audiobooks, and a simple web browser.
- **› Sony Reader**: Sony's system (1.0.07), from the card, with root and ADB.
- **No card**: the reader starts its original system, untouched.

Everything is done from **Windows** with double-click scripts that check each step, verify what they write and
keep a log.

## 👉 [Start here: the complete step-by-step guide](docs/en/guide.md)

> Using an AI assistant (Claude Code, Codex, Copilot...)? Point it to [AGENTS.md](AGENTS.md) first.

## How it works, in short

| Step | Script | What it does |
|---|---|---|
| 1 | `1-write-sd.cmd` | Downloads [jpa's image](https://jpa.kapsi.fi/stuff/other/) (Sony 1.0.07 that starts from the microSD), checks it, and writes and verifies the card. |
| 2–3 | (hands) | Open the reader and hold 3 wires on the UART pads with clips. **No soldering.** |
| 4 | `2a-uboot-listen.cmd` | Only listens, to check the wiring. |
| 5 | `2b-uboot-test.cmd`, `2c-uboot-install.cmd` | Copies your reader's Id and screen calibration to the card. Then changes **only** the U-Boot start-up settings (128 KiB) so that the card starts first, with the internal memory as fallback. Everything is checked first, and the write is verified. `2z-uboot-undo.cmd` restores the original. |
| 6 | `3-install.cmd` | Over USB (ADB): boot menu, KOReader (`prstux.img` from [Releases](../../releases)), plugins and patches. It can also make the books partition use the whole card. |
| — | `backup-sd.cmd` | Full, verified copy of the card, to restore if it dies. |

You need a 3.3 V USB-serial adapter (a few euros), a 2.2 kΩ resistor, a microSD of 8–32 GB, a card reader for
the PC and a plastic pry tool. See the [list](docs/en/guide.md#2-what-you-need).

> **Status:** tested on one PRS-T1 with firmware **1.0.05** in its internal memory (the card runs jpa's
> 1.0.07), in daily use. Readers with another internal version should work, because `2b-uboot-test` checks
> the U-Boot settings before changing anything, but they have not been tested. The menus of the own plugins
> (inicio, musica, navegador) are in Spanish. Use at your own risk: see the [disclaimer](#disclaimer).
>
> **Testers wanted:** if you try it on your reader, please tell us in
> [Discussions](../../discussions) whether it worked or not, and your internal firmware version.

## Disclaimer

This is a personal project, shared as is, in the hope that it is useful. **There is no warranty of any kind**: it is
not guaranteed to work on your reader, and it may contain errors. Opening the reader, connecting to its UART and
changing its U-Boot settings can **damage it or leave it unusable**, and the scripts erase whole microSD cards.

**You are solely responsible for what you do with it.** The author accepts no liability for any damage or loss
(to the reader, the PC, cards, books or any other data) arising from the use of this project, its scripts or its
guides. Read the guide, check every step and make backups. If you are not comfortable with that, do not use it.

This adds to the "no warranty" and "limitation of liability" sections (15 and 16) of the [GPL v3 licence](LICENSE).
Third-party software (jpa's image, KOReader, ShelfSync, Debian) is covered by its own terms.

## What is in this repository

| Folder | Content |
|---|---|
| `windows/` | The PowerShell scripts started by the `.cmd` files. |
| `device/` | Files copied to the card: the boot menu (`install-recovery.sh`, `menu-arranque`, images), the KOReader start scripts, the `koreader-extra` plugins and patches. |
| `koreader/` | Patches against KOReader v2026.07.1 for the T1 (device, keys, power, plugin folder on the card, Calibre, autosuspend), neutral default settings, and the ShelfSync patch. |
| `prstux/` | `build-prstux.sh`: builds `prstux.img` from the original sources (KOReader, Debian 8 armhf), with checksums. See [prstux/README.md](prstux/README.md). |
| `src/menu/` | Source of the boot menu: C program, image generator and build script. The binary is reproducible. |
| `docs/` | Guides (EN/ES) and photos. |

## What this repository downloads

Nothing else is needed: the scripts download the rest from its original source and check it (links checked 2026-12-06).

| What | From | Downloaded by | Checked with |
|---|---|---|---|
| jpa's microSD image (Sony 1.0.07 + ADB + root), 667 MB | jpa.kapsi.fi | `1-write-sd` | SHA-1 of the unpacked image |
| `prstux.img` (KOReader for the T1), 320 MiB | this project's [Releases](../../releases) | `3-install` | its `.sha256` |
| ShelfSync 1.8.5 | github.com/Lyfts/ShelfSync | `3-install` | SHA-256 |
| adb (Android platform-tools) | dl.google.com (latest version) | `3-install` | — (HTTPS from Google) |
| KOReader v2026.07.1 for Kobo, Debian 8 armhf packages | github.com/koreader, archive.debian.org | `prstux/build-prstux.sh` (only if you build `prstux.img`) | SHA-256 |
| Bootlin armv7 musl toolchain | toolchains.bootlin.com | `src/menu/build-menu.sh` (only if you change the menu) | SHA-256 |

> **jpa's image has a single source.** There is no working mirror (the archive.org capture cannot be downloaded),
> and it cannot be included here because it contains Sony's firmware. **Keep a copy of the `.xz` file.**

## Credits and licences

- **jpa (Petteri Aimonen)**: the microSD image with ADB and root, and the UART pad photo. The image is downloaded
  from his site, not redistributed here (it contains Sony's firmware).
- **[KOReader](https://github.com/koreader/koreader)** (AGPL-3.0) and its `sony-prstux` target. `prstux.img`
  contains unmodified KOReader v2026.07.1 for Kobo plus the patches in `koreader/patches` (AGPL-3.0, like
  KOReader). Source: KOReader's tag `v2026.07.1` plus those patches.
- **[ShelfSync](https://github.com/Lyfts/ShelfSync)** by Lyfts (MIT): downloaded by the installer.
  `koreader/shelfsync/api.lua` is its modified file (MIT).
- **Debian 8 "jessie"** armhf packages in `prstux.img` (glibc, busybox, ALSA, mpg123; GPL/LGPL): sources at
  https://archive.debian.org/debian/pool/main/.
- **Sony** service manual: linked, not included.
- Everything else (scripts, menu, plugins `inicio`, `musica`, `navegador`, documentation, photos):
  **GPL-3.0**, see [LICENSE](LICENSE).

Sony, PRS-T1 and Reader are trademarks of Sony Group Corporation. This project is not affiliated with Sony.
