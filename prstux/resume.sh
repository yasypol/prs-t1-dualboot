#!/bin/sh

set -x

# --- T1 (2026-12-04, kb/ESTADO.md): DVFS ---
# El DVFS por hardware (mxc_dvfs_core) provocaba cuelgues mudos al volver a la carga en el primer minuto tras arrancar
# (12 arranques sin fallo con él apagado). Al despertar se apaga (CPU fija a 800 MHz) y se reactiva a los 60 s, salvo
# que entretanto se haya vuelto a dormir o despertar (token en /tmp/dvfs-token; suspend.sh lo reactiva al dormir).
DVFS=/sys/devices/platform/mxc_dvfs_core.0/enable
# Gobernador: userspace, como lo deja Android de Sony (2026-12-07, kb/ESTADO.md): con él manda el DVFS por hardware
# (160 MHz en reposo, 800 con trabajo). El "conservative" que ponía PRSTUX, junto con apagar y reactivar el DVFS,
# dejaba la CPU clavada a 800 MHz en reposo (más consumo). Va antes de apagar el DVFS, igual que en el arranque.
echo userspace >/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor
echo 0 > $DVFS
tok=$$-$(date +%s)
echo $tok > /tmp/dvfs-token
( sleep 60; [ "$(cat /tmp/dvfs-token 2>/dev/null)" = "$tok" ] && echo 1 > $DVFS ) </dev/null >/dev/null 2>&1 &

# wake all devices up
echo on >/sys/power/state

# wait for resume to complete
cat /sys/power/wait_for_fb_wake

# --- T1 ---
for f in /sys/class/usb_composite/*/enable; do echo "resume: $f=$(cat $f)"; done
echo 1 > /sys/class/usb_composite/adb/enable
