#!/bin/sh
# Populate /data/rp09_tproxy/xtables with links to the router's stock iptables
# extension directory, so XTABLES_LIBDIR can point at one directory.
set -eu
D=/data/rp09_tproxy
mkdir -p "$D/xtables"
for f in /usr/lib/iptables/*.so; do
    [ -f "$f" ] || continue
    b=$f
    b=${b##*/}
    if [ ! -e "$D/xtables/$b" ] && [ ! -L "$D/xtables/$b" ]; then
        ln -s "$f" "$D/xtables/$b"
    fi
done
count=$(ls "$D/xtables" | wc -l | tr -d ' ')
[ "$count" -ge 2 ] || { echo "xtables dir has only $count entries: $D/xtables" >&2; exit 1; }
echo "xtables ready: $count entries in $D/xtables"
