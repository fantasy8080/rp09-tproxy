#!/bin/sh
# RP09 (Xiaomi BE7200 Pro) 1.0.36, Linux 6.6.47: TPROXY kernel module loader.
# Called by the firewall include 'rp09_tproxy' before the ShellCrash/OpenClash hooks.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:$PATH
D=/data/rp09_tproxy
K=$D/kmods
LOG=$D/load.log
changed=0
[ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ] && mv -f "$LOG" "$LOG.1" >/dev/null 2>&1
for m in nf_socket_ipv4 nf_socket_ipv6 nf_tproxy_ipv4 nf_tproxy_ipv6 xt_socket xt_TPROXY; do
    if grep -q "^$m " /proc/modules; then continue; fi
    if ! insmod "$K/$m.ko" >>"$LOG" 2>&1; then
        echo "ERROR insmod $m failed (boot_id=$(cat /proc/sys/kernel/random/boot_id))" >>"$LOG"
        exit 0
    fi
    if ! grep -q "^$m " /proc/modules; then
        echo "ERROR $m not present after insmod (boot_id=$(cat /proc/sys/kernel/random/boot_id))" >>"$LOG"
        exit 0
    fi
    changed=1
done
if [ "$changed" = 1 ]; then
    echo "OK loaded all 6 (boot_id=$(cat /proc/sys/kernel/random/boot_id), $(date))" >>"$LOG"
fi
exit 0
