#!/system/bin/busybox sh
# Vigilante USB (Android de la SD, root, fuera del chroot). Uso: busybox sh usb-vigia.sh [registro] &
# Sony (usb_pwr_ctl_d) descarga g_android al quitar el cable y lo recarga al ponerlo; tras suspender,
# el gadget volvía sin ADB (2026-11-29). Registra cada cambio y, cuando g_android reaparece, reinicia adbd.
# v2 (2026-12-01): la v1 lanzaba cat ×3 + ps + sleep cada 2 s ⇒ ~2,5 s de CPU por minuto con el lector despierto
# (la mitad de toda la CPU en reposo; ~19 min de CPU en 7,9 h). Ahora solo órdenes internas del shell ([ y read)
# y un sleep cada 5 s; ps solo cuando cambia el estado. Copia de la v1: backups/usb-vigia-v1-20261201.sh.
# Ojo: en busybox 1.17.4, $(busybox applet) devuelve vacío; en $() solo toolbox (cat, ps, date).
B=/system/bin/busybox
L=${1:-/mnt/sdcard/.prstux/usb-vigia.log}   # en Android: /data/local/tmp/… (Sony desmonta la FAT al compartirla)
$B mkdir -p ${L%/*}
INTERVALO=5
echo $$ > /data/local/tmp/usb-vigia.pid
echo "$(date) inicio pid $$ (v2, cada ${INTERVALO} s)" >> $L
prev=""; pm=""
while :; do
    if [ -d /sys/module/g_android ]; then m=1; else m=0; fi
    e=-; [ -r /sys/class/usb_composite/adb/enable ] && read e < /sys/class/usb_composite/adb/enable
    v=-; [ -r /sys/class/power_supply/sub_cpu_usb/online ] && read v < /sys/class/power_supply/sub_cpu_usb/online
    s="g_android=$m adb_enable=$e vbus=$v"
    if [ "$s" != "$prev" ]; then
        case "$(ps)" in *"/sbin/adbd"*) a=1 ;; *) a=0 ;; esac   # ps solo al cambiar (es lo más caro)
        echo "$(date) $s adbd=$a" >> $L
        prev="$s"
    fi
    if [ "$pm" = 0 ] && [ "$m" = 1 ]; then
        # g_android recién cargado: adbd puede tener abierto el dispositivo del módulo anterior
        $B sleep 2
        e=-; [ -r /sys/class/usb_composite/adb/enable ] && read e < /sys/class/usb_composite/adb/enable
        [ "$e" = 0 ] && echo 1 > /sys/class/usb_composite/adb/enable
        stop adbd; $B sleep 1; start adbd
        echo "$(date) -> g_android recargado: adb_enable=$e, adbd reiniciado" >> $L
    fi
    pm=$m
    $B sleep $INTERVALO
done
