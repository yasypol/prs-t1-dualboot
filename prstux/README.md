# prstux.img (KOReader for the PRS-T1)

`prstux.img` is a small Linux system (an ext3 file of 320 MiB) that lives on the FAT partition of the microSD.
When you choose **‹** in the boot menu, `arrancar-prstux.sh` does the following:
1. stops Android;
2. mounts the image, the card and the parts of Sony's `/system` that are needed (Wi-Fi driver);
3. starts KOReader inside it (`chroot`).

Nothing is installed in the reader's partitions.

**You do not need to build it.** `3-install.cmd` downloads the ready-made one from this project's *Releases*
page and checks its SHA-256. Build it yourself only if you want to change something or check it.

## Build it (Linux or WSL)

```
# Windows: install WSL once (PowerShell as administrator):  wsl --install -d Ubuntu
sudo apt install curl dpkg patch e2fsprogs python3
cd prstux
sudo ./build-prstux.sh
```

The result is `out/prstux.img` with its `out/prstux.img.sha256`. `3-install.cmd` uses it if it exists (or pass it
with `-PrstuxImage <file>`).

What the script does, step by step (see its comments):
1. Downloads into `dl/` (and reuses them later), checking every file's SHA-256:
   - the KOReader v2026.07.1 Kobo package;
   - the Debian 8 armhf packages: glibc, libgcc, busybox-static, ALSA and mpg123.
2. Unpacks them into a temporary root in `/var/tmp/prstux-build`, adds the `/etc` files, the Wi-Fi scripts and
   `udhcpc.script`.
3. Applies `../koreader/patches/*.diff`:
   - `sony-prstux` device: keys, framebuffer, power, DVFS, suspend and resume;
   - plugin loading from `koreader-extra`;
   - autosuspend: no automatic sleep while USB power is connected (the POWER key cannot wake it then);
   - Calibre wireless: longer discovery wait, and no automatic sleep while connected to Calibre;
   - Calibre metadata: keeps the book rating (used by the 5-star shelf of the `inicio` plugin).
4. Installs `koreader-t1.sh`, `suspend.sh`, `resume.sh`, `set-wifi.sh` and the neutral default settings in
   `../koreader/settings`.
5. Creates the image with `mke2fs -d` (files owned by root) and checks it with `e2fsck`.

It never touches any disk: it only writes in `dl/`, `out/` and the temporary folder.

## Licences
- KOReader: AGPL-3.0. Its source is the `v2026.07.1` tag at https://github.com/koreader/koreader, plus the patches
  in `../koreader/patches`.
- Debian packages: their own licences (mostly GPL/LGPL). Their sources are at https://archive.debian.org/debian/pool/main/.
- The scripts in this folder: GPL-3.0.
