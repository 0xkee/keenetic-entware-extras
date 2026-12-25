#!/bin/bash
# Profile WebUI status endpoints on a router: forks, wall time, CPU per script.
# Runs each status.sh --json directly (bypasses nginx cache) — the cost of one
# cache miss, i.e. what every dashboard poll costs when TTL expires.
#
# Usage:
#   ./scripts/profile-ui.sh <host-name|ip> [runs]
#   ./scripts/profile-ui.sh router-1 3
#
# Metrics (per endpoint, averaged over runs):
#   forks — new PIDs during the run (/proc/loadavg last_pid delta; includes
#           background system forks, so it is an upper bound)
#   wall  — seconds
#   cpu   — busy jiffies from /proc/stat (all cores, 1/100 s; includes system
#           background load — compare runs, not absolute values)
# Plus memory snapshot: MemAvailable, load, top RSS processes.
# Read-only: does not change router config. Requires: jq, ssh.
set -eu

HOSTS_FILE="$(dirname "$0")/../.project/target-hosts.json"
TARGET="${1:?usage: $0 <host-name|ip> [runs]}"
RUNS="${2:-1}"

HOST="$TARGET"
if [ -f "$HOSTS_FILE" ] && command -v jq >/dev/null; then
    _h=$(jq -r --arg n "$TARGET" '[.[] | select(.name == $n)][-1].host // empty' "$HOSTS_FILE")
    [ -n "$_h" ] && HOST="$_h"
fi

# Remote part: POSIX sh (BusyBox ash), passed via stdin.
ssh -o BatchMode=yes -o ConnectTimeout=15 "root@${HOST}" "RUNS=${RUNS} sh -s" <<'REMOTE'
B=/opt/keenetic-entware-extras
cpu_busy() { awk '/^cpu /{print $2+$3+$4+$7+$8}' /proc/stat; }
last_pid() { awk '{print $5}' /proc/loadavg; }
uptime_cs() { awk '{printf "%d", $1 * 100}' /proc/uptime; }

printf '%-20s %7s %7s %7s %7s\n' endpoint forks wall_s cpu out_B
for s in geo-split smartdns-geo-conf smartdns-redirect webui; do
    f="$B/$s/scripts/status.sh"
    [ -x "$f" ] || continue
    tf=0; tw=0; tc=0; ob=0; i=0
    while [ "$i" -lt "$RUNS" ]; do
        p0=$(last_pid); c0=$(cpu_busy); t0=$(uptime_cs)
        ob=$("$f" --json 2>/dev/null | wc -c)
        t1=$(uptime_cs); c1=$(cpu_busy); p1=$(last_pid)
        d=$((p1 - p0))
        [ "$d" -lt 0 ] && d=$((d + $(cat /proc/sys/kernel/pid_max)))  # PID wraparound
        tf=$((tf + d)); tw=$((tw + t1 - t0)); tc=$((tc + c1 - c0))
        i=$((i + 1))
    done
    printf '%-20s %7d %7s %7d %7d\n' "$s" $((tf / RUNS)) \
        "$(awk -v w="$tw" -v r="$RUNS" 'BEGIN{printf "%.1f", w / r / 100}')" $((tc / RUNS)) "$ob"
done

echo
grep -E '^(MemTotal|MemAvailable):' /proc/meminfo | tr -s ' '
echo "loadavg: $(cut -d' ' -f1-3 /proc/loadavg)"
echo "top RSS (kB):"
for p in /proc/[0-9]*; do
    r=$(awk '/^VmRSS/{print $2}' "$p/status" 2>/dev/null)
    [ -n "$r" ] && echo "$r $(tr '\0' ' ' < "$p/cmdline" 2>/dev/null | cut -c1-60)"
done | sort -rn | head -8
REMOTE
