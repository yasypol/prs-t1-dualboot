#!/bin/sh
# Se ejecuta DENTRO del chroot (rootfs prstux). Lanza KOReader con el target sony-prstux adaptado al T1.
# Registro: /mnt/onboard/.prstux/koreader-t1.log (= /mnt/sdcard del Android, partición FAT de la SD).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export HOME=/root LC_ALL=en_US.UTF-8 TMPDIR=/tmp
# Fuentes añadidas por el usuario desde el PC (FAT de la SD); ver koreader-extra/LEEME.txt
export EXT_FONT_DIR=/mnt/onboard/koreader-extra/fonts
[ -x /bin/ls ] || /bin/busybox --install -s /bin
cd /koreader || exit 1
echo "=== $(date) arranque KOReader T1"
# Código de salida 85 = reinicio pedido desde KOReader (como en Kobo)
while :; do
    ./luajit reader.lua -d   # sin carpeta: usa home_dir (ajuste del usuario o el del T1)
    rc=$?
    killall mpg123 aplay 2>/dev/null   # plugin musica: que no siga sonando sin KOReader
    echo "=== $(date) KOReader terminó con $rc"
    [ "$rc" -eq 85 ] || break
done
exit $rc
