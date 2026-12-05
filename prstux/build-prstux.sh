#!/bin/bash
# build-prstux.sh - Builds prstux.img: the Linux "chroot" that runs KOReader on the Sony PRS-T1.
#
# What it contains (everything downloaded from the original sources and checked by SHA-256):
#   - glibc, libgcc and busybox from Debian 8 "jessie" armhf (archive.debian.org)
#   - ALSA (aplay/amixer) and mpg123 from Debian 8, for the music/audiobook plugin
#   - KOReader v2026.07.1 for Kobo (github.com/koreader/koreader), patched for the PRS-T1 (../koreader/patches)
#   - the PRS-T1 start, Wi-Fi and power scripts of this repository (this folder)
#   - neutral default settings (../koreader/settings): no personal data
# Output: out/prstux.img (ext3, 320 MiB) and out/prstux.img.sha256
#
# Needs Linux or WSL (Windows: "wsl --install -d Ubuntu") with: bash curl dpkg-deb python3 patch mke2fs (>= 1.43).
#   sudo apt install curl dpkg patch e2fsprogs python3
# Run as root (the image must contain root-owned files):   sudo ./build-prstux.sh
# It only writes inside ./dl (downloads, reused), ./out and /var/tmp/prstux-build. It never touches any disk.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
DL=$HERE/dl
OUT=$HERE/out
# Temporary root filesystem: always on a Linux filesystem (a Windows folder under /mnt/c would lose owners and links)
WORK=${WORK:-/var/tmp/prstux-build}
R=$WORK/rootfs
IMG=$OUT/prstux.img
SIZE=${SIZE:-320M}

[ "$(id -u)" = 0 ] || { echo "Run as root: sudo $0"; exit 1; }
for t in curl dpkg-deb python3 patch mke2fs sha256sum; do command -v $t >/dev/null || { echo "Missing tool: $t"; exit 1; }; done

DEBIAN=http://archive.debian.org/debian/pool/main
KO_URL=https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kobo-v2026.07.1.zip
# file  sha256  url
DOWNLOADS="
libc6_2.19-18+deb8u10_armhf.deb ccfc4a10a1654454ad07ac381d55dc1bfe0787ebbcd87b42ac05402777ce41b5 $DEBIAN/g/glibc/libc6_2.19-18%2Bdeb8u10_armhf.deb
libgcc1_4.9.2-10+deb8u1_armhf.deb a456c21c4805a3003586a492af1ddd68083de81f75f3da0807732ad44306541c $DEBIAN/g/gcc-4.9/libgcc1_4.9.2-10%2Bdeb8u1_armhf.deb
busybox-static_1.22.0-9+deb8u1_armhf.deb 14205ee92d07f991d70fad2421977de65c5a85244ef402054e3763f6b8d16a4d $DEBIAN/b/busybox/busybox-static_1.22.0-9%2Bdeb8u1_armhf.deb
alsa-utils_1.0.28-1_armhf.deb a15e06a1deb4606142e9bf75fd9df6ca86d4411cd9c8d483449a52ca535c9f14 $DEBIAN/a/alsa-utils/alsa-utils_1.0.28-1_armhf.deb
libasound2_1.0.28-1_armhf.deb afe9a6f08b518170060c7e71f2aac8f63253661817487cf9f30083497c38ed81 $DEBIAN/a/alsa-lib/libasound2_1.0.28-1_armhf.deb
libasound2-data_1.0.28-1_all.deb 3eb437f80b8042d4670367b14a017f7c530d7077aec6e0cc6368610e986d0ce8 $DEBIAN/a/alsa-lib/libasound2-data_1.0.28-1_all.deb
libltdl7_2.4.2-1.11_armhf.deb eae6f77894852e4fd1e0d4300f9543b4fae643e15f2368ac58679c619873efe9 $DEBIAN/libt/libtool/libltdl7_2.4.2-1.11_armhf.deb
libmpg123-0_1.20.1-2+deb8u1_armhf.deb d120c4d491c6e3cede542be2aa3e1229404e0fec44bcb079e40560915d11c544 $DEBIAN/m/mpg123/libmpg123-0_1.20.1-2%2Bdeb8u1_armhf.deb
mpg123_1.20.1-2+deb8u1_armhf.deb 27422b3b51736c00a7ca73896a53b13ef3017266a7a8bd248b3f164a3fa4bdfa $DEBIAN/m/mpg123/mpg123_1.20.1-2%2Bdeb8u1_armhf.deb
koreader-kobo-v2026.07.1.zip 0f36a62ce73b12516f969e4ad7862cc06920afb03c7bd4db29a0d990bdd84b2f $KO_URL
"

echo "== 1/6 Downloads (cached in $DL)"
mkdir -p "$DL"
echo "$DOWNLOADS" | while read -r f sum url; do
    [ -n "$f" ] || continue
    if [ ! -f "$DL/$f" ] || ! echo "$sum  $DL/$f" | sha256sum -c --quiet - 2>/dev/null; then
        echo "   downloading $f"
        curl -fL --retry 3 -o "$DL/$f.part" "$url"
        mv "$DL/$f.part" "$DL/$f"
    fi
    echo "$sum  $DL/$f" | sha256sum -c --quiet - || { echo "SHA-256 MISMATCH: $f (deleted, run again)"; rm -f "$DL/$f"; exit 1; }
    echo "   ok $f"
done

echo "== 2/6 Base system (Debian 8 armhf: glibc, libgcc, busybox)"
rm -rf "$WORK"; mkdir -p "$R" "$OUT"; rm -f "$IMG" "$IMG.sha256"
mkdir -p "$R"/{bin,sbin,etc,dev,proc,sys,tmp,root,system,mnt/onboard,var/run,usr/bin,usr/sbin}
for d in libc6_2.19-18+deb8u10_armhf.deb libgcc1_4.9.2-10+deb8u1_armhf.deb busybox-static_1.22.0-9+deb8u1_armhf.deb; do
    dpkg-deb -x "$DL/$d" "$R"
done
rm -rf "$R"/usr/share/{doc,man,lintian,locale} "$R"/usr/lib/arm-linux-gnueabihf/gconv
ln -sf busybox "$R/bin/sh"
printf '/lib/arm-linux-gnueabihf\n/usr/lib/arm-linux-gnueabihf\n' > "$R/etc/ld.so.conf"
echo "root:x:0:0:root:/root:/bin/sh" > "$R/etc/passwd"
echo "root:x:0:" > "$R/etc/group"
echo "PRS-T1" > "$R/etc/PRSTUX"
printf 'nameserver 8.8.8.8\n' > "$R/etc/resolv.conf"
printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=1\nap_scan=1\n' > "$R/etc/wpa_supplicant.conf"
chmod 600 "$R/etc/wpa_supplicant.conf"
install -m 755 "$HERE/udhcpc.script" "$R/etc/udhcpc.script"

echo "== 3/6 Sound (ALSA + mpg123, only the files the music plugin needs)"
T=$WORK/snd; mkdir -p "$T"
for d in alsa-utils_1.0.28-1_armhf.deb libasound2_1.0.28-1_armhf.deb libasound2-data_1.0.28-1_all.deb libltdl7_2.4.2-1.11_armhf.deb libmpg123-0_1.20.1-2+deb8u1_armhf.deb mpg123_1.20.1-2+deb8u1_armhf.deb; do
    dpkg-deb -x "$DL/$d" "$T"
done
L=usr/lib/arm-linux-gnueabihf
mkdir -p "$R/$L/mpg123" "$R/usr/share"
cp -a "$T/usr/bin/aplay" "$T/usr/bin/amixer" "$R/usr/bin/"
cp -a "$T/usr/bin/mpg123.bin" "$R/usr/bin/mpg123"
cp -a "$T/$L"/libasound.so.2* "$T/$L"/libltdl.so.7* "$T/$L"/libmpg123.so.0* "$R/$L/"
cp -a "$T/$L/mpg123/output_alsa.so" "$T/$L/mpg123/output_dummy.so" "$R/$L/mpg123/"
cp -a "$T/usr/share/alsa" "$R/usr/share/"
rm -rf "$T"

echo "== 4/6 KOReader v2026.07.1 (Kobo package) + PRS-T1 patches"
# zipfile does not keep permissions or symlinks: restore them from external_attr
python3 -I - "$DL/koreader-kobo-v2026.07.1.zip" "$R" <<'EOF'
import zipfile, sys, os, stat
z = zipfile.ZipFile(sys.argv[1]); dst = sys.argv[2]; nx = nl = 0
for i in z.infolist():
    m = i.external_attr >> 16
    p = os.path.join(dst, i.filename)
    if stat.S_ISLNK(m):
        os.makedirs(os.path.dirname(p), exist_ok=True)
        if os.path.lexists(p): os.remove(p)
        os.symlink(z.read(i).decode(), p); nl += 1; continue
    z.extract(i, dst)
    if m and not i.is_dir():
        os.chmod(p, stat.S_IMODE(m)); nx += bool(m & 0o111)
print(f"   zip: {len(z.infolist())} entries, {nx} executables, {nl} symlinks")
EOF
test -x "$R/koreader/luajit" || { echo "luajit is not executable"; exit 1; }
for p in "$REPO"/koreader/patches/*.diff; do
    echo "   patch $(basename "$p")"
    patch -d "$R" -p1 --forward --no-backup-if-mismatch -s < "$p"
done
rm -f "$R/koreader/koreader.sh" "$R/koreader/nickel.sh"   # Kobo launcher, not used
install -m 755 "$HERE/set-wifi.sh" "$R/koreader/set-wifi.sh"
install -m 755 "$HERE/suspend.sh" "$R/koreader/suspend.sh"
install -m 755 "$HERE/resume.sh" "$R/koreader/resume.sh"
chmod 755 "$R"/koreader/*.sh
install -m 755 "$HERE/koreader-t1.sh" "$R/koreader-t1.sh"

echo "== 5/6 Links to the SD card (koreader-extra) and default settings"
# User patches and dictionaries live on the FAT partition of the SD card (folder koreader-extra), so they can be
# changed from the PC; plugins are found there by the pluginloader patch, fonts by EXT_FONT_DIR (koreader-t1.sh).
ln -s /mnt/onboard/koreader-extra/patches "$R/koreader/patches"
rm -rf "$R/koreader/data/dict"; ln -s /mnt/onboard/koreader-extra/dict "$R/koreader/data/dict"
mkdir -p "$R/koreader/settings"
install -m 644 "$REPO/koreader/settings/settings.reader.lua" "$R/koreader/settings.reader.lua"
for f in gestures.lua filemanager_menu_order.lua reader_menu_order.lua; do
    install -m 644 "$REPO/koreader/settings/$f" "$R/koreader/settings/$f"
done
chown -R 0:0 "$R"

echo "== 6/6 Image ext3 $SIZE"
du -sh "$R"
mke2fs -q -F -t ext3 -L prstux -d "$R" -E root_owner=0:0 "$IMG" "$SIZE"
e2fsck -fn "$IMG" >/dev/null && echo "   e2fsck OK"
( cd "$OUT" && sha256sum prstux.img > prstux.img.sha256 && cat prstux.img.sha256 )
rm -rf "$WORK"
echo "Done: $IMG"
