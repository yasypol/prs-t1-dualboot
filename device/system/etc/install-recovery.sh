#!/system/bin/busybox sh
# install-recovery.sh v4 - SD de jpa en el PRS-T1 (servicio flash_recovery de init.rc: root, oneshot).
# v1 (2026-11-29, kb/ESTADO.md): crea /dev/block/vold/179:64 -> SD para que las librerías de Sony lean versión/ID/MAC.
# v2 (2026-11-30, investigacion/linux-koreader F4): MENÚ DE ARRANQUE. Para zygote nada más empezar (aún precargando
#   clases, antes de crear system_server), muestra el menú (menu-arranque) y:
#     ‹ -> KOReader: monta la FAT de la SD y lanza /data/local/tmp/arrancar-prstux.sh; al salir de KOReader, reinicia.
#     › o sin tecla en 6 s o CUALQUIER fallo -> start zygote (Android normal).
#   Para desactivar el menú sin tocar /system: borrar /data/local/prstux-menu/menu-arranque.
#   Copia de la v1: backups/install-recovery.sh.sd-v1 (MD5 74a031a0…243a).
# v3 (2026-11-30): el menú RECUERDA la última elección ($M/ultima: android|koreader) y la usa por defecto
#   (imagen menu-<defecto>.gray). Si falta la imagen o el binario, Android como siempre.
B=/system/bin/busybox
M=/data/local/prstux-menu
LOG=/data/local/tmp/menu-arranque.log

eleccion=android
defecto=$(cat $M/ultima 2>/dev/null)
$B test "$defecto" = koreader || defecto=android
if $B test -x $M/menu-arranque && $B test -f $M/menu-$defecto.gray; then
    stop zygote
    echo "$(date) inicio menú (defecto $defecto)" >> $LOG
    $M/menu-arranque $M/menu-$defecto.gray 6 $defecto >> $LOG 2>&1
    rc=$?
    echo "$(date) menú rc=$rc" >> $LOG
    if $B test $rc -eq 10 && $B test -f /data/local/tmp/arrancar-prstux.sh; then
        eleccion=koreader
    else
        start zygote
    fi
    echo $eleccion > $M/ultima
fi

if $B test $eleccion = koreader; then
    # Sin system_server nadie monta la FAT (la monta vold por orden de MountService): se monta aquí
    i=0
    while ! $B test -b /dev/block/mmcblk0p4 && $B test $i -lt 20; do $B sleep 1; i=$((i+1)); done
    $B grep -q " /mnt/sdcard " /proc/mounts || \
        $B mount -t vfat -o rw,noatime,utf8,uid=1000,gid=1015,fmask=0002,dmask=0002 /dev/block/mmcblk0p4 /mnt/sdcard \
        >> $LOG 2>&1
    echo "$(date) lanzando KOReader" >> $LOG
    $B sh /data/local/tmp/arrancar-prstux.sh >> $LOG 2>&1
    echo "$(date) KOReader terminó: reinicio" >> $LOG
    $B sync
    reboot
    exit 0
fi

# --- v4: vigilante USB también en Android (al enchufar con el sistema en marcha, g_android vuelve con adb/enable=0) ---
if $B test -f /data/local/tmp/usb-vigia.sh; then
    [ -f /data/local/tmp/usb-vigia.pid ] && kill $(cat /data/local/tmp/usb-vigia.pid) 2>/dev/null
    $B setsid $B sh /data/local/tmp/usb-vigia.sh /data/local/tmp/usb-vigia-android.log </dev/null >/dev/null 2>&1 &
fi

# --- v1: nodo de la eMMC para las librerías de Sony (solo Android) ---
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  $B test -d /dev/block/vold && break
  $B sleep 1
done
$B test -d /dev/block/vold || mkdir /dev/block/vold
$B test -e /dev/block/vold/179:64 || $B mknod /dev/block/vold/179:64 b 179 0
chown root.system /dev/block/vold/179:64
chmod 0664 /dev/block/vold/179:64
