#!/bin/sh
# Wi-Fi del PRS-T1 dentro del chroot prstux (sustituye a set-wifi.sh de PRSTUX, que usaba wmiconfig).
# Necesita /system de Android montado en el chroot (driver, firmware y wpa_supplicant de Sony).
# Secuencia de Sony (libhardware_legacy + init.rc): insmod /system/wifi/ar6000.ko; wpa_supplicant -Dwext -iwlan0.
# Uso: set-wifi.sh on|off
CONF=/etc/wpa_supplicant.conf
RUN=/var/run/wpa_supplicant
log() { echo "set-wifi: $*"; }

if [ "$1" = "on" ]; then
    grep -q '^ar6000 ' /proc/modules || insmod /system/wifi/ar6000.ko
    i=0; while [ ! -e /sys/class/net/wlan0 ] && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done
    [ -e /sys/class/net/wlan0 ] || { log "no aparece wlan0"; exit 1; }
    ifconfig wlan0 up
    # El wpa_supplicant de Sony pasa a uid wifi (1010) al arrancar: la config y el socket deben ser suyos
    mkdir -p $RUN
    chown 1010:1010 $RUN $CONF; chmod 770 $RUN; chmod 660 $CONF
    if ! pidof wpa_supplicant >/dev/null; then
        rm -f $RUN/wlan0
        /system/bin/wpa_supplicant -B -Dwext -iwlan0 -c $CONF -P /var/run/wpa_supplicant.pid
    fi
    log "encendido"
else
    [ -f /var/run/udhcpc.pid ] && kill "$(cat /var/run/udhcpc.pid)" 2>/dev/null
    killall wpa_supplicant 2>/dev/null
    sleep 1
    [ -e /sys/class/net/wlan0 ] && ifconfig wlan0 down
    grep -q '^ar6000 ' /proc/modules && rmmod ar6000
    log "apagado"
fi
exit 0
