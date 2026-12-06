# Complete guide: dual boot from the microSD on the Sony PRS-T1

[Versión en español](../es/guia.md)

When you finish, your PRS-T1 shows this menu **every time you turn it on with the microSD inside**:

![boot menu](../img/menu-en.png)

- **‹ (page back)** → **KOReader**: a modern reader with EPUB, PDF, CBZ, FB2 and MOBI support, dictionaries,
  Wi-Fi, wireless book transfer from Calibre, ShelfSync (Goodreads), a home screen with shelves, MP3 music and
  audiobooks, and a simple web browser.
- **› (page forward)** → **Sony Reader**: Sony's own system (firmware 1.0.07), running from the card, with root
  and ADB.
- If you press nothing, it starts **your last choice** after 6 seconds.
- **Without the microSD**, the reader starts its original system from the internal memory, as always.

## Contents
1. [What changes on the reader, and the risks](#1-what-changes-on-the-reader-and-the-risks)
2. [What you need](#2-what-you-need)
3. [Prepare the PC](#3-prepare-the-pc)
4. [Step 1: write the microSD](#4-step-1-write-the-microsd)
5. [Step 2: open the reader](#5-step-2-open-the-reader)
6. [Step 3: connect the adapter to the UART pads](#6-step-3-connect-the-adapter-to-the-uart-pads)
7. [Step 4: listen (check the wiring)](#7-step-4-listen-check-the-wiring)
8. [Step 5: test and install booting from the microSD](#8-step-5-test-and-install-booting-from-the-microsd)
9. [Step 6: close the reader and install the menu and KOReader](#9-step-6-close-the-reader-and-install-the-menu-and-koreader)
10. [Daily use](#10-daily-use)
11. [Backing up the microSD](#11-backing-up-the-microsd)
12. [Troubleshooting](#12-troubleshooting)
13. [Uninstall](#13-uninstall)
14. [Known limitations](#14-known-limitations)

---

## 1. What changes on the reader, and the risks

**Only one thing changes in the internal memory (eMMC):** a 128 KiB block that holds the start-up settings
of U-Boot, the program that starts the reader. With the new settings, U-Boot tries the microSD first. If
there is no card, or it cannot be read, U-Boot starts the internal memory as always.

- Sony's system, your books and your settings in the internal memory are **not touched**.
- The reader keeps a factory copy of the original settings, and the `undo` mode of step 5 puts it back.
- The script checks everything **before** writing:
  - that the card is the right one;
  - that it understands your original settings (it rebuilds them with the same CRC);
  - that the kernel on the card is valid.
  After writing, it reads the block back and compares it.

**Real risks:**
- Opening the case can break a plastic clip or a flat cable if you force it. Go slowly.
- Wiring the adapter wrongly (for example at 5 V) can damage the board. Use **3.3 V** and the resistor.
- If the write in step 5 is cut half-way (for example, by a flat battery), the reader may not start until you
  repeat step 5 over the UART. So **charge the battery** first.
- This has been tested on **one** PRS-T1 with firmware 1.0.05 in its internal memory (the card runs jpa's
  1.0.07). The internal version matters because step 5 changes the U-Boot of the internal memory. The script's
  checks should notice a different reader and stop without writing anything, but no other device has been tried.

**You do this at your own risk.** There is no warranty that it works, and the author is not responsible for any damage
or loss: see the [disclaimer](../../README.md#disclaimer) and the GPL v3 licence (no warranty).

## 2. What you need

| Item | What for | Notes |
|---|---|---|
| **microSD, 8 to 32 GB** (SDHC) | the new system and your books | The image is 3.99 GB; many "4 GB" cards are smaller. The reader supports up to 32 GB. Prefer a known brand (SanDisk, Samsung, Kingston). |
| **USB card reader** for the PC | writing the card | One with a microSD slot, or a microSD→SD adapter. |
| **3.3 V USB-serial adapter** (CP2102, CH340, FT232…) | talking to U-Boot | If it has a 3V3/5V jumper, set it to **3V3**. You use its **GND, TXD and RXD** pins only, never the 5V or 3V3 (power) pins. ![adapters](../img/usb-serial-adapters.jpg) |
| **3 female dupont wires** (for the adapter) | connections | |
| **2.2 kΩ resistor** (1 to 4.7 kΩ is fine) | protecting the reader's RX input | The reader's UART runs at about 2.9 V; the adapter's TXD can output up to 3.6 V. |
| **Small clamps, clips or insulating tape** | holding the wires on the pads | The pads are bare copper and hard to solder: **no soldering needed**. The wire tip only has to press firmly on the pad. |
| **Plastic pry tool** (or an old plastic card) | opening the back cover | Nothing metal in the case seam. |
| **Precision Phillips screwdriver (#00)** | M1.4 board screws | |
| **A paper clip** | RESET button (hole) | Never a pencil lead: it can break inside. |
| **Micro-USB cable** | charging and connecting the reader | |
| **Multimeter** (optional) | checking GND, and that there is no 5 V | |

## 3. Prepare the PC

You need **Windows 10 or 11**.

1. Download this project: green **Code → Download ZIP** button on GitHub, and unzip it, for example to
   `C:\prs-t1-dualboot`. You can also use `git clone`. Prefer a short path.
2. Install **7-Zip** (https://www.7-zip.org). It is needed to unpack the card image.
3. Plug the **USB-serial adapter** into the PC. Windows usually installs its driver by itself. If *Device
   Manager* shows it with a yellow warning, install the maker's driver:
   - CP2102: Silicon Labs "CP210x VCP Drivers";
   - CH340: WCH "CH341SER".
   It must appear under *Ports (COM & LPT)* as `COMx`.
4. **Charge the reader's battery to 100 %.**

Start the scripts with a **double click** on the `.cmd` files in the main folder. Each one keeps a record of
what it did in the `logs\` folder. If something fails, that file is what to read, or to show when you ask for
help.

> If Windows SmartScreen warns that the file comes from the Internet, choose "More info" → "Run anyway". You can
> also right-click the ZIP → Properties → "Unblock" **before** unzipping.

## 4. Step 1: write the microSD

The image is the one made by **jpa** (Petteri Aimonen): Sony's 1.0.07 system prepared to start from the
microSD, with root and ADB. The script downloads it from his site, unpacks it and checks
its SHA-1. The image is **not included in this repository**, because it contains Sony's firmware.

1. Put the microSD into the PC's card reader. **If Windows offers to format it: Cancel.** This happens every
   time the card is in the PC; always ignore it.
2. Double-click **`1-write-sd.cmd`** and accept the administrator prompt.
3. It downloads ~1 GB and unpacks 3.8 GB. This takes a few minutes.
4. It lists the USB disks. Check that the size matches your card and type the disk number.
5. Type `YES` (capitals) to confirm. **The whole card is erased.**
6. At the end it reads the card back and compares. You must see `DONE AND VERIFIED`.

If the script cannot download it, download it by hand from
https://jpa.kapsi.fi/stuff/other/sd_card_PRS-T1_1.0.07_adb_enabled.bin.xz,
put it in the project's `downloads\` folder and run the script again.

> **Keep a copy of that `.xz` file (667 MB).** jpa's site is its only source: there is no working mirror (the
> archive.org capture cannot be downloaded). Any copy is fine, because the script checks the SHA-1 of the
> unpacked image (`536264be955c40379cf56b497327a1214a0c9dd0`).

**Keep the card out of the reader for now.** It goes in at step 4.

## 5. Step 2: open the reader

Official reference: **Sony's service manual**, section 2 "DISASSEMBLY", pages 3 to 7. It has drawings of every
clip and screw:
https://projects.mobileread.com/reader/users/porkupan/PRST1/docs/PRS-T1%20989329901.pdf.
Keep it open while you work. Below is a summary of it, plus what happens in practice.

**First:** turn the reader off, **take out the microSD** if there is one, and unplug the USB cable. Put a cloth
or paper underneath so the screen does not get scratched.

### 2a. Back cover (manual, section 2-2)
The back cover is **only clipped**, with no screws. It has 4 clips at the top, 5 on each side and 5 at the bottom.
1. Push the pry tool into the seam between the back cover and the front frame, starting at the **top**.
2. Slide it along the seam to release the top clips.
3. Do the **two sides** in the same way, from top to bottom.
4. Lift the cover from the top and slide it upwards. The 5 bottom clips come out by themselves. Do not bend
   the cover backwards.

You see this (battery on the left, copper foil in the middle):

![reader open](../img/open-rear-en.jpg)

> **Take care with the flat cable marked in red**, the one that goes to the lower board (USB and buttons). It
> comes loose easily. If it is half out, USB does not work well and the buttons may not respond. When you
> close the reader, check that it is **fully inserted** in both of its connectors.

### 2b. Turn the board over (manual, section 2-3)
The UART pads are on the side of the board that **faces the screen**. So you have to take the main board out
of the frame and turn it over.
1. Gently peel off the adhesive sheets that cover connectors ("sheet AL" and "sheet (cable)" in the manual).
   Keep them, to put them back later.
2. Release the **Wi-Fi antenna connector** (a small round button with a thin wire): pull it straight up with a
   fingernail or the pry tool.
3. Open the connectors of the **flat cables** that join the board to the screen and to the lower board: lift
   the small latch and slide the cable out without pulling at an angle.
4. Remove the board's **screws** (M1.4, about 11). Keep them in order: one has a different size (M1.4 × 1.6).
5. **The battery is soldered to the board** (red, black and white wires under black tape). The manual
   unsolders it, but **you do not need to**. Lift the board together with the battery and turn it over towards
   the battery side, like a book page, **without stretching those wires**.

This is the side that faces the screen. The pads are top right:

![board side that faces the screen](../img/board-screen-side.jpg)

> To turn the reader on and reset it in this state, the lower board (buttons, RESET and micro-USB) must stay
> connected through its flat cable. If it came loose when you turned the board over, connect it again before
> you go on. The screen is not needed: you follow what the reader does on the PC.

## 6. Step 3: connect the adapter to the UART pads

The group has **4 columns × 3 rows**. You use the three pads of the **bottom-right corner** (with the board
turned as in the photo above):

![UART pads](../img/uart-pads-en.jpg)

| Reader pad | Position | Goes to… |
|---|---|---|
| **GND** | column 4, row 2 | adapter **GND** |
| **TX** (out of the reader) | column 4, row 3 | adapter **RXD** |
| **RX** (into the reader) | column 3, row 3 | **2.2 kΩ resistor** → adapter **TXD** |

**Order of connection (important):**
1. **Plug the adapter into the PC first**, with nothing on its pins. If you plug it in with the wires already on
   the reader while the reader is on, the adapter is half-powered through its pins and Windows reports an
   "unknown USB device".
2. Connect **GND** and **TX** (pad TX → adapter RXD). That is enough to listen (step 4).
3. For step 5, also connect **RX**: pad RX → resistor → adapter TXD. The resistor can sit in the middle of the
   dupont wire, with its legs pushed into the female connectors.
4. **Do not connect** the adapter's 5V, VCC or 3V3 pins: the reader runs on its own battery.

**Holding the wires without soldering:** strip a couple of millimetres at the tip, or use the metal tip of the
dupont wire. Rest it right on top of the pad and hold it there with a small clamp, a clip, or a piece of tight
insulating tape. What matters is that it **does not move**. The RX pad is the one that fails most: if the reader
"does not stop" in step 5, it is almost always a bad contact on RX.

## 7. Step 4: listen (check the wiring)

1. **Put the written microSD** into its slot on the reader (on the lower board).
2. Double-click **`2a-uboot-listen.cmd`**. It finds the COM port itself, or asks you if there are several.
3. Turn the reader on (POWER button, or plug in the USB cable), or press **RESET** with the paper clip.
4. You must see text like this:
   ```
   U-Boot 2009.08 (Sep 27 2011 - 09:33:22)
   Hit any key to stop autoboot:  ...
   Linux version 2.6.35.3 ...
   ```
   - **Clean, readable text:** GND and TX are right. Close the window.
   - **Nothing:** check GND and TX. The reader's TX must go to the adapter's **RXD**; nothing shows if they are
     swapped.
   - **Garbage characters:** a loose contact on GND or TX.

This step writes nothing anywhere.

## 8. Step 5: test and install booting from the microSD

Before you start: charged battery and **all three** wires connected (step 3).

### 5a. Test (writes nothing to the internal memory)
1. Double-click **`2b-uboot-test.cmd`**.
2. When it says `Waiting for U-Boot`, press **RESET**. The script sends spaces to stop the automatic start and
   gets the `MX50_ARM2 U-Boot >` prompt.
   - If it says `U-Boot did not stop`, the **RX** pad has no contact. Reseat that wire and press RESET again;
     the script keeps waiting.
3. It checks that the card has the jpa image and that the internal memory belongs to a PRS-T1. Each check is
   shown as a green `OK: ...`.
4. It **copies two blocks that belong to your reader** onto the microSD:
   - **Id**: model and serial number;
   - **Waveform**: the calibration of your e-ink screen. Without it, the screen looks wrong when started from
     the card.
5. It starts the microSD **once**, only in RAM. If you see the Linux kernel starting with `bootdev=0`, **the
   test passed**.

### 5b. Install (writes the start-up settings to the internal memory)
1. Double-click **`2c-uboot-install.cmd`**. Type `YES` to confirm **before** you press RESET. There is no time
   afterwards: at the U-Boot prompt, the reader restarts by itself after ~10 s without commands.
2. Press **RESET** when asked.
3. It repeats the checks and copies of 5a. Then it:
   - reads your start-up settings and checks that they are the original ones;
   - rebuilds them with the same CRC, which proves that it understood them;
   - prepares the new settings and loads them into the reader's RAM;
   - checks that U-Boot computes the same CRC and that the card is bootable.
4. Only if everything is `OK`, it writes 256 sectors to the internal memory (offset 0xC0000), reads them back
   and compares them.
5. It resets the reader. You must see **`IT STARTED FROM THE microSD BY ITSELF`**.

If any `ERROR` appears before `WRITING`, **nothing was written** to the internal memory. If something fails
afterwards (for example, a wire comes off), the script says so: run `2z-uboot-undo.cmd` to restore the original
settings.

**You no longer need the wires.** Disconnect them: first from the reader, then the adapter from the PC.

## 9. Step 6: close the reader and install the menu and KOReader

### Closing
1. Turn the reader off: hold POWER, or press RESET and wait until the screen stops changing.
2. Turn the board back over carefully, without stretching the battery wires, and put it in place.
3. Connect **all** flat cables. Check that the cable to the lower board is fully inserted at both ends.
4. Connect the Wi-Fi antenna, then put back the screws and the adhesive sheets.
5. Fit the cover: first the bottom clips, then press along the sides until they click.

The **touch** (infrared) only works when the board sits properly in the frame. If it does not react to your
finger after closing, check that the board is in place and that the flat cables are fully in.

### First start and installation (USB)
1. Turn the reader on with the microSD inside. The **Sony Reader** from the card starts (there is no menu yet).
   If this is the first start, go through its first screens (language, etc.).
2. Connect the reader to the PC with USB. If the reader asks whether to connect to the computer ("data
   transfer mode"), **say no** or cancel: the installer needs the card mounted on the reader. Windows 10/11
   installs the ADB driver by itself.
3. Double-click **`3-install.cmd`**. It:
   - asks for the language, `es` or `en`, for the boot menu and KOReader;
   - offers to **make the books partition use the whole card**, if there is unused space (recommended). It
     first copies the partition's files to the PC (`backups\` folder), then copies them back. The reader
     restarts once.
   - downloads **`prstux.img`** (KOReader and what it needs, about 320 MB) from this project's *Releases* page, or
     uses one you built yourself (see `prstux/README.md`);
   - copies the menu, the scripts, `koreader-extra` (plugins and patches), ShelfSync and `prstux.img`, and checks
     their checksums.
4. At the end the reader restarts and **the menu** appears. Press **‹** for KOReader.

If something goes wrong, the installer stops and says why. Its record is in `logs\install-*.txt`. You can
safely run it again.

**Updating** to a new version of this project: `3-update.cmd` copies the scripts, menu, plugins and patches
again, **without touching** `prstux.img` or your KOReader settings.

## 10. Daily use

**When you turn it on:** the menu appears. **‹** = KOReader, **›** = Sony Reader. If you press nothing, it starts
your last choice after 6 s.

**Books:**
- **By cable:** connect USB **from the Sony Reader** and accept data transfer mode. Copy the books to the card's
  drive (the one with `prstux.img`), for example into `Sony_Reader\books\` or `Books\`.
- **Calibre, wireless (KOReader):** in Calibre, choose "Connect/share" → "Start wireless device connection". In
  KOReader, choose menu → Tools → Calibre → Connect. Books go to `Sony_Reader/books/Calibre`.
  **Unplug the USB cable first.** While the reader is plugged into the PC, Calibre's USB driver for the PRS-T1
  takes the device, and the wireless connection never starts.
- The reader's internal memory (the READER drive) is **not used** when starting from the card.

**Wi-Fi in KOReader:** top menu → network icon → Wi-Fi.

**Included plugins** (their menus are in Spanish):
- **inicio** (home): a home screen with your last book and shelves (Library, Collections, Genres if you use Calibre
  tags…). The HOME key comes back here and MENU opens options. You can search and sort.
- **musica** (music): plays MP3 files from the card: music in `Audio/Musica/`, audiobooks in `Audio/Audiolibros/`
  (one folder per book, with its chapters). Hold
  the bottom-right corner for the control panel.
- **navegador** (browser): a simple web browser (text and images), with a Wikipedia button and a dictionary on
  long-press.
- **ShelfSync** (by Lyfts, MIT licence): syncs your reading with Goodreads and other services. See its
  documentation: https://github.com/Lyfts/ShelfSync. This project patches it to check TLS certificates and to
  wait longer, because the T1's Wi-Fi is slow.

**Dictionaries and fonts:** copy dictionaries (StarDict format) to `koreader-extra/dict/` and fonts
(.ttf/.otf) to `koreader-extra/fonts/` on the card (see `koreader-extra/README.txt`).

**From KOReader back to the Sony Reader:** top menu → Exit → **Reboot the device**, then choose **›** in the boot
menu.
**Power off:** top menu → Exit → Power off, or hold POWER.

**And the internal memory?** Take the microSD out (with the reader off) and turn it on: your usual reader starts,
just as it was.

## 11. Backing up the microSD

Cards die. Every now and then, make a full copy (books, settings, reading positions…):
1. Turn the reader off, take out the microSD and put it in the PC's card reader (**do not format it** if
   Windows asks).
2. Double-click **`backup-sd.cmd`**. It **only reads** the card:
   - it saves `backups\sd-YYYYMMDD\sd-YYYYMMDD.img` with its `.sha1`;
   - it reads the card twice and compares. You must see `BACKUP OK`.
3. Keep a second copy somewhere else (external disk, NAS…).

**Restoring** onto a new card of the same size or bigger: open a console in the project folder and run
`1-write-sd.cmd -Image backups\sd-YYYYMMDD\sd-YYYYMMDD.img`. Then put the card in the reader and that is all.
You do not need to repeat step 5: the start-up settings are still in the internal memory.

If the card has damaged areas, the script stops at the first read error. Many USB card readers stop answering
until they are unplugged. The script tells you what to do:
1. Unplug the card reader and plug it in again.
2. Run `backup-sd.cmd -Resume -Skip <sector>`.

Skipped blocks are saved as zeros and listed in `.skipped.txt`. **If any block was skipped, replace the card soon.**

## 12. Troubleshooting

| Symptom | Likely cause | What to do |
|---|---|---|
| Step 4: no text | GND or TX wrong, or TX/RXD swapped | Pad TX → adapter RXD. Check GND. Is it the right COM port? |
| Step 4: garbage | loose contact | Hold the wires more firmly. |
| Step 5: `U-Boot did not stop` | the **RX** pad receives nothing (bad contact, or the resistor is not in series) | Reseat that wire, keeping the resistor in line, and press RESET again. |
| Windows: "unknown USB device" when plugging the adapter | it is powered through its pins by the reader | Plug the adapter into the PC **before** wiring it to the reader. |
| Step 5: `the active environment is the normal one (it is not...)` | the reader is in recovery mode, or was modified before | Stop. Keep the log and ask for help (Issues). |
| Step 5: `the microSD has the jpa image` fails | badly written card, or the card is not in | Repeat step 1. Push the card fully in. |
| USB does not work, or the buttons do not respond | the lower board's flat cable is half out | Open the reader and seat it properly at both ends. |
| The touch does not respond | the board is not seated in the frame | Seat the board again and put back its screws. |
| `3-install`: "does not appear over ADB" | data transfer mode is on, a bad cable, or it is not the Sony Reader of the card | Turn data transfer mode off, try another cable or USB port, and start **›**. |
| `3-install`: "/system is not mmcblk0p10" | the reader is running its internal memory | Is the card in? Was step 5b done? |
| Choosing **‹** goes back to the Sony Reader | `prstux.img` is missing or damaged | Run `3-install.cmd` again. |
| Calibre does not find the reader over Wi-Fi | the USB cable is plugged in, or a firewall blocks Calibre | Unplug USB and allow Calibre in the Windows firewall. |
| Ghosting or bad contrast | the card has no Waveform. This happens if you write it again from the jpa image. | Repeat step 5a, which copies it. A backup made with `backup-sd` already contains it, so restoring a backup needs no opening. |
| ShelfSync stops sending to Goodreads (your reading stays queued) although it worked before | Goodreads sometimes asks for an anti-bot check (AWS WAF), and the copied cookie stops working within hours | Copy the cookie from your browser into ShelfSync again. To avoid doing it by hand: an automatic refresher, such as the official [goodreads-cookie-refresher](https://github.com/Lyfts/goodreads-cookie-refresher) (Docker, needs a PC or NAS with plenty of memory), set in ShelfSync → Goodreads → "Cookie Auto-Refresh URL". |

**Never** enter the recovery mode of the internal memory (HOME + MENU at power-on) to "fix" something: it can
erase the reader. To go back to the original, use `2z-uboot-undo.cmd`, or simply take the card out.

## 13. Uninstall

- **To use the original reader, just take the microSD out.** U-Boot does not find it and starts the internal
  memory.
- **To remove the new start-up settings too:** open the reader, connect the UART (steps 2 and 3) and run
  **`2z-uboot-undo.cmd`**. It puts back the original settings (the factory copy at 0xF00000), reads them back
  and compares them.

## 14. Known limitations

- The own plugins (inicio, musica and navegador) have **Spanish-only** menus. KOReader and the boot menu use the
  language you chose.
- Tested on one PRS-T1 with firmware 1.0.05 in its internal memory (the card runs jpa's 1.0.07). Step 5 stops without writing anything if your reader's
  settings do not have the expected form.
- KOReader runs inside the card's system; it does not replace it. That is why you restart the reader to go from
  KOReader back to the Sony Reader.
- The jpa image is from 2014: the Sony Reader's own browser and store are of little use today.
