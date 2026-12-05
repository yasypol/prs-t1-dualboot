#!/system/bin/busybox sh
# Se ejecuta en el Android 1.0.07 de la SD, como root (adb shell). F3a: KOReader en chroot.
# Uso: busybox sh arrancar-prstux.sh            -> para Android (stop zygote), monta y lanza KOReader
#      busybox sh arrancar-prstux.sh montar     -> solo monta (para inspeccionar)
# Para volver a Android: REINICIAR (adb reboot). "start zygote" deja system_server en bucle (hallazgos F2).
# Solo usa: el archivo /mnt/sdcard/prstux.img, un loop nuevo y montajes; no escribe en ninguna partición.
B=/system/bin/busybox
IMG=/mnt/sdcard/prstux.img
R=/data/local/prstux
LOOP=/dev/block/loop7
# Traza de diagnóstico (2026-12-02, kb/ESTADO.md "KOReader no arrancaba desde el menú"): cada paso con sync, para
# saber dónde se para si vuelve a fallar. Copia sin traza: backups/arrancar-prstux-antes-traza-20261202.sh.
TZ_LOG=/data/local/tmp/traza-ko.log
T() { echo "$(date) [$$] $*" >> $TZ_LOG; $B sync; }
T "=== inicio arrancar-prstux.sh $*"
# ARREGLO (2026-12-04, kb/ESTADO.md): cuelgues mudos al pasar de reposo a carga en el arranque (12/12 bien así). Se desactiva el
# DVFS por hardware (CPU fija a 800 MHz) hasta +60 s después del chroot (ver más abajo).
DVFS=/sys/devices/platform/mxc_dvfs_core.0/enable
echo 0 > $DVFS || true
T "DVFS: $(cat $DVFS) f=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)"
set -e
# Android tiene el framebuffer en /dev/graphics/fb0; KOReader abre /dev/fb0 (/dev es tmpfs: se pierde al reiniciar)
T "fb0/img/loop"
$B test -e /dev/fb0 || $B ln -s graphics/fb0 /dev/fb0
$B test -f $IMG || { echo "falta $IMG"; exit 1; }
$B test -b $LOOP || $B mknod $LOOP b 7 7
$B mkdir -p $R
T "montando imagen"
if ! $B grep -q " $R " /proc/mounts; then
    $B losetup $LOOP $IMG
    $B mount -t ext3 -o noatime $LOOP $R
fi
T "imagen montada; binds"
for d in dev proc sys; do
    $B grep -q " $R/$d " /proc/mounts || $B mount -o bind /$d $R/$d
done
$B grep -q " $R/dev/pts " /proc/mounts || $B mount -t devpts devpts $R/dev/pts 2>/dev/null || true
$B grep -q " $R/tmp " /proc/mounts || $B mount -t tmpfs -o size=16m tmpfs $R/tmp
# /system de Android (solo lectura en origen): driver y firmware del Wi-Fi, wpa_supplicant
$B mkdir -p $R/system
$B grep -q " $R/system " /proc/mounts || $B mount -o bind /system $R/system
$B mkdir -p $R/mnt/onboard
$B grep -q " $R/mnt/onboard " /proc/mounts || $B mount -o bind /mnt/sdcard $R/mnt/onboard
echo "montado en $R"
T "montado"
[ "$1" = "montar" ] && exit 0
# Vigilante USB (fuera del chroot, script aparte): ver usb-vigia.sh
[ -f /data/local/tmp/usb-vigia.pid ] && kill $(cat /data/local/tmp/usb-vigia.pid) 2>/dev/null || true
T "lanzando vigilante USB"
$B setsid $B sh /data/local/tmp/usb-vigia.sh </dev/null >/dev/null 2>&1 &
# Wakelock propio mientras se para Android (2026-12-04, kb/ESTADO.md): si el Android de Sony ya había escrito "mem"
# en /sys/power/state, al matar Zygote nadie vuelve a escribir "on" y el kernel se suspende a mitad del script
# [hipótesis]. Con el wakelock no puede suspender; tras parar Android, "on" deja "main" cogido (como en los arranques
# buenos) y se suelta el propio. KOReader (suspend.sh/resume.sh) gestiona después mem/on.
echo prstux-arranque > /sys/power/wake_lock || true
T "wakelock cogido"
T "stop zygote"
stop zygote || true
T "zygote parado"
# mediaserver de Android tiene abierto /dev/snd/pcmC0D0p aunque Zygote esté parado: sin esto mpg123 da
# "Device or resource busy" (plugin musica, 2026-11-30). Se vuelve a arrancar al reiniciar en Sony Reader.
T "stop media"
stop media || true
T "media parado; echo on"
echo on > /sys/power/state || true
echo prstux-arranque > /sys/power/wake_unlock || true
T "wakelock soltado"
T "sleep 2"
$B sleep 2
T "pan 0,0"
# Android deja la pantalla en el 2.º búfer (pan=0,896); KOReader dibuja en el 1.º (yoffset 0)
echo 0,0 > /sys/class/graphics/fb0/pan
T "pan hecho"
set +e   # a partir de aquí, que un código de salida de KOReader no corte el apagado
$B rm -f $R/tmp/koreader-accion
$B mkdir -p /mnt/sdcard/.prstux
# DVFS (2026-12-04, kb/ESTADO.md): se apagó al empezar; se reactiva a los 60 s de lanzar KOReader, salvo que KOReader
# haya dormido/despertado entretanto (suspend.sh/resume.sh gestionan entonces el DVFS; token en $R/tmp/dvfs-token).
echo arranque-$$ > $R/tmp/dvfs-token
(
    $B sleep 60
    if [ "$(cat $R/tmp/dvfs-token)" = "arranque-$$" ]; then
        echo 1 > $DVFS
        echo "$(date) [$$] DVFS reactivado (+60 s): $(cat $DVFS)" >> $TZ_LOG
    else
        echo "$(date) [$$] DVFS: no se reactiva (lo gestiona resume.sh)" >> $TZ_LOG
    fi
) </dev/null >/dev/null 2>&1 &
T "chroot KOReader"
$B chroot $R /bin/sh /koreader-t1.sh >> /mnt/sdcard/.prstux/koreader-t1.log 2>&1
rc=$?
T "KOReader salió rc=$rc"
# Apagar/reiniciar pedido desde KOReader (lo anota en /tmp/koreader-accion; ver parchear-t1.py)
acc=$(cat $R/tmp/koreader-accion 2>/dev/null)
echo "KOReader salió rc=$rc acción=${acc:-ninguna}"
case "$acc" in
    poweroff)
        $B sleep 2   # que se lea "Powered off"
        /data/local/prstux-menu/menu-arranque --blanco
        $B sync; reboot -p ;;
    reboot)
        $B sync; reboot ;;
esac
exit $rc
