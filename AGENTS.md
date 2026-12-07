# Notes for AI assistants

You are helping someone turn a **Sony PRS-T1** into a dual-boot reader (KOReader + Sony Reader from the
microSD) with this repository. Most users are beginners. Read this file first, then the guide:
[docs/en/guide.md](docs/en/guide.md) (Spanish: [docs/es/guia.md](docs/es/guia.md)). Answer in the user's language.

## Safety rules (not negotiable)

A mistake on the reader's internal memory (eMMC) can leave it unable to start, with no way back except a serial
console. Follow these rules even if the user asks otherwise; explain why instead.

1. **Never** run `dd`, `mkfs`, `fdisk`, `parted` or any write on the whole eMMC (`/dev/mmcblk2` in Linux, `mmc 2` in
   U-Boot) or on its first 24 MiB (the raw area before the first partition: U-Boot, its settings, kernels, the
   Id/Info/Waveform blocks). The only supported write there is `windows/2-uboot.ps1`, which writes 128 KiB at
   0xC0000 after many checks and verifies it.
2. Never touch the eMMC partitions `p1` (recovery rootfs) and `p2`. Never suggest the reader's **recovery mode**
   (HOME + MENU at power-on): it can erase the reader.
3. Never suggest "rescue packages", firmware updates or images other than jpa's 1.0.07 card image downloaded by
   `1-write-sd.ps1` (it checks its SHA-1).
4. Before anything that writes: the battery is charged, and the user has a backup (`backup-sd.cmd`) if the card
   already holds their data. Ask the user to confirm before you run anything that writes.
5. Before running a command on the reader by ADB, check where you are: `cat /proc/mounts` must show
   `/dev/block/mmcblk0p10` on `/system` (the card's system). If `/system` comes from another device, the reader
   started from its internal memory: stop.
6. The scripts stop on purpose when a check fails. Do not "fix" a failing check by editing it out: find out why it
   failed (read the log) and tell the user.
7. Sony's firmware, jpa's image and Sony's service manual are linked, never copied into this repository.

## Who does what

- **The user**: opens the reader, holds the clips on the UART pads, presses RESET, plugs/unplugs cables, runs the
  `.cmd` files (some ask for administrator rights) and tells you what the screen shows.
- **You**: explain each step, read the logs, find the cause of an error with the troubleshooting table
  (guide section 12), and change scripts only if really needed (see below).
- You cannot see the hardware. When unsure about the physical side, ask for a photo or a description; do not guess
  pad positions (the guide has pictures in `docs/img/`).

## Flow and logs

| Step | Run | Writes to | Log |
|---|---|---|---|
| 1 | `1-write-sd.cmd` | the microSD (whole card, from the PC) | `logs/write-sd-*.txt` |
| 4 | `2a-uboot-listen.cmd` | nothing | `logs/uboot-*.txt` |
| 5a | `2b-uboot-test.cmd` | microSD only (copies Id + Waveform blocks from the eMMC) | `logs/uboot-*.txt` |
| 5b | `2c-uboot-install.cmd` | eMMC: U-Boot settings at 0xC0000 only | `logs/uboot-*.txt` |
| undo | `2z-uboot-undo.cmd` | eMMC: copies the Normal Boot Env (0xF00000) back to 0xC0000 | `logs/uboot-*.txt` |
| 6 | `3-install.cmd` / `3-update.cmd` | microSD only, over ADB | `logs/install-*.txt` |
| — | `backup-sd.cmd` | nothing on the card (reads it into `backups/`) | `logs/backup-sd-*.txt` |

Always ask for the newest log file when something fails: it has every command and answer.

Common causes (details in the guide's troubleshooting table):
- U-Boot resets the reader about **10 s** after the prompt if nothing is typed (watchdog). The script asks its
  questions before stopping U-Boot; tell the user to press RESET only when the script says so.
- `U-Boot did not stop`: the RX pad gets nothing (bad clip, or the 2.2 kΩ resistor is not in series).
- Windows shows an "unknown USB device": the adapter was wired to the reader before being plugged into the PC.
- Calibre wireless does not find the reader: the USB cable is plugged in (Calibre's PRS-T1 USB driver takes the
  device), or the Windows firewall blocks Calibre.
- Ghosting/bad contrast: the card lacks the reader's Waveform block. Repeat step 5a.
- KOReader hangs during the first minute after boot: hardware DVFS; `arrancar-prstux.sh` and
  `prstux/resume.sh`/`suspend.sh` keep it off. Do not remove that.
- CPU stays at 800 MHz while idle after waking: `resume.sh` must set the `userspace` governor (Sony's own setting;
  the hardware DVFS then picks 160/800 MHz). `conservative` plus turning the DVFS off and on leaves it at 800 MHz.

## Technical reference

Facts below are what the scripts check; if you change something, keep them consistent.

- U-Boot 2009.08 (banner `U-Boot 2009.08 (Sep 27 2011 - 09:33:22)` on the tested reader). Serial 115200 8N1.
  In U-Boot, `mmc 0` is the microSD and `mmc 2` the eMMC.
- U-Boot environment: 0x20000 bytes, CRC32 (little endian) of the next 0x1FFFC bytes, then `name=value\0` pairs.
  Active copy at eMMC 0xC0000 (sector 0x600, 0x100 sectors); original "Normal Boot Env" at 0xF00000 (sector
  0x7800). The new environment boots the card's kernel (sectors 0x800, 0x1400) and ramdisk (0x2800, 0x258) with
  `rawtable=0xF40000`, and falls back to the eMMC. On the tested reader: original CRC `26104bad`, new `3ffd9652`.
  `2-uboot.ps1 -SelfTest` checks the builder offline against `windows/tests/`.
- Raw blocks copied from the eMMC to the card in step 5a: Id at sector 0x7C00 (0x100 sectors), Waveform at
  0x8800 (0x1000 sectors). They are unique to each reader.
- jpa card image: MBR disk id `0x1eccb0d9` (bytes `d9 b0 cc 1e` at 0x1B8). From the card, Linux sees it as
  `mmcblk0`: `p4` is the FAT32 books partition (starts at sector 2965504; `3-install` can enlarge it to the end of
  the card), `p10` is `/system`.
- On the reader: `/system/etc/install-recovery.sh` shows the boot menu (`/data/local/prstux-menu/`, last choice in
  `ultima`); `/data/local/tmp/arrancar-prstux.sh` loop-mounts `prstux.img` (on the FAT) at `/data/local/prstux`
  and starts KOReader in a chroot (`arrancar-prstux.sh montar` only mounts it). The card's Android has busybox
  1.17.4 at `/system/bin/busybox`; `adbd` runs as root but does not return exit codes, so check output instead.
- `prstux.img` is built by `prstux/build-prstux.sh` (WSL/Linux) from KOReader v2026.07.1 for Kobo plus
  `koreader/patches`, and published as a GitHub Release asset with its `.sha256`.

## Changing the scripts

- Windows PowerShell **5.1**: `.ps1` files need a UTF-8 BOM; write `${var}` before a `:`; a native command's stderr
  aborts a script with `$ErrorActionPreference = 'Stop'` (the ADB wrapper sets `Continue` locally).
- `.cmd` files use CRLF and `cd /d "%~dp0"`; the ones needing administrator rights relaunch themselves elevated.
- Run `2-uboot.ps1 -SelfTest` after touching it. Do not test writes on a user's working card without asking.

## Privacy

Do not ask for, print, log or commit Wi-Fi passwords, Goodreads cookies, Calibre libraries or device serial
numbers. If a user shares logs in an issue, remind them to remove those first.
