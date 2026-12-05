#!/bin/sh

set -x

# --- T1 (2026-12-04, kb/ESTADO.md): DVFS ---
# resume.sh apaga el DVFS por hardware ~60 s al despertar (cuelgues mudos al volver a la carga). Antes de dormir se
# deja como siempre (activado) y se anula el temporizador pendiente del último despertar.
echo suspend > /tmp/dvfs-token
echo 1 > /sys/devices/platform/mxc_dvfs_core.0/enable

# disable Wi-Fi
./set-wifi.sh off

# enter sleep, disabling all devices except CPU
echo mem >/sys/power/state

# set minimum CPU frequency during sleep
echo powersave >/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor

# wait for sleep to complete
cat /sys/power/wait_for_fb_sleep
