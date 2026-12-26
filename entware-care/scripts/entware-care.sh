#!/opt/bin/sh
# entware-care — looks after Entware: updates with automatic rollback, health.
#
# How an update works:
#   1. opkg plan → download old AND new .ipk, copy /opt/etc and kee configs
#   2. arm the rollback: a cron job (every minute) + check at boot
#   3. install, repair side effects, compare health with the state before
#   4. fine → disarm; otherwise (or on hang / power loss) → old versions back
#
# The job runs from a copy in the transaction directory: the package itself
# may be among the updated ones.
# shellcheck disable=SC1091
# shellcheck disable=SC3043  # 'local' supported by ash/busybox sh
set -eu

PATH="/opt/sbin:/opt/bin:/usr/sbin:/usr/bin:/sbin:/bin"
# readlink: called through the /opt/bin/entware-care link
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
. "$SCRIPT_DIR/../../lib/common.sh"
. "$SCRIPT_DIR/../config/defaults.conf"
# shellcheck source=/dev/null
if [ -f "$SCRIPT_DIR/../config/config.conf" ]; then . "$SCRIPT_DIR/../config/config.conf"; fi

BASE="/opt/keenetic-entware-extras"
STATE="/opt/var/lib/entware-care"
TXN="$STATE/txn"
LOCK="$STATE/lock"
QUEUE="$STATE/queue"  # updates that wait: one empty file per target
CRON_FILE="/opt/etc/crontab"
SELF="$BASE/entware-care/scripts/entware-care.sh"
KEE_PKGS="keenetic-entware-extras geo-split geo-split-data smartdns-geo-conf smartdns-redirect net-check webui sys-tune entware-care aggregate6"
KEE_RELEASES="https://github.com/0xkee/keenetic-entware-extras/releases/download"
AGGR6_RELEASES="https://github.com/0xkee/aggregate6/releases/download"
TAB="$(printf '\t')"
# What the job is for: a group, package names, or "-" for a check. The WebUI
# shows progress and result where the update was started.
TARGET="-"
VERBOSE=1  # print the log to stdout too; off for cron, boot and the WebUI

# Entware programs, cron too, run in UTC: the router keeps its zone in /etc/TZ.
# Not exported: daemons restarted by an update would inherit it.
ROUTER_TZ="$(cat /etc/TZ 2>/dev/null || true)"
local_date() { if [ -n "$ROUTER_TZ" ]; then TZ="$ROUTER_TZ" date "$1"; else date "$1"; fi; }

# ── Log and state files ──────────────────────────────────────────────────────

say() {
  printf '%s %s\n' "$(local_date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
  if [ -n "$VERBOSE" ]; then printf '%s\n' "$1"; fi
}

logged() { "$@" >> "$LOG_FILE" 2>&1; }

trim_log() {
  local size
  if [ ! -f "$LOG_FILE" ]; then return 0; fi
  size="$(wc -c < "$LOG_FILE")"
  if [ "$size" -gt 262144 ]; then
    tail -n 500 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
  fi
}

# Write a state file atomically: status.sh may read it at any moment
# Args: $1 - name, stdin - content
put() { cat > "$STATE/$1.tmp" && mv "$STATE/$1.tmp" "$STATE/$1"; }

# Args: $1 - step, $2 - message
set_job() { printf '%s\t%s\t%s\n' "$1" "$TARGET" "${2:-}" | put job; }

# Results of the other targets: file results, "target <tab> state <tab> message".
# A finished group replaces the results of its packages.
# Args: $1 - target, $2 - its new state
other_results() {
  local target state message
  if [ ! -f "$STATE/results" ]; then return 0; fi
  while IFS="$TAB" read -r target state message; do
    if [ "$target" = "$1" ]; then continue; fi
    if [ "$2" = "done" ] && [ "$(pkg_group "${target%% *}")" = "$1" ] && ! is_group "$target"; then continue; fi
    printf '%s\t%s\t%s\n' "$target" "$state" "$message"
  done < "$STATE/results"
}

# Args: $1 - done|not_started|rolled_back|failed, $2 - message
set_result() {
  local lines
  lines="$(other_results "$TARGET" "$1")"
  { if [ -n "$lines" ]; then printf '%s\n' "$lines"; fi; printf '%s\t%s\t%s\n' "$TARGET" "$1" "$2"; } | put results
  say "$2"
  logger -t "$LOG_TAG" "$2" 2>/dev/null || true
}

# ── Lock ─────────────────────────────────────────────────────────────────────

lock_alive() {
  local pid
  pid="$(cat "$LOCK/pid" 2>/dev/null)" || return 1
  # The name check protects from a pid reused after a reboot
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null \
    && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'entware-care'
}

# A job was killed: what waited for it is forgotten too
clear_dead_job() {
  if [ ! -d "$LOCK" ] || lock_alive; then return 0; fi
  sleep 1  # the owner may be about to write its pid
  if ! lock_alive; then rm -rf "$LOCK" "$QUEUE"; fi
}

# shellcheck disable=SC2012  # package names only, the order by time is needed
next_in_queue() { ls -1tr "$QUEUE" 2>/dev/null | head -n 1; }

acquire_lock() {
  clear_dead_job
  mkdir "$LOCK" 2>/dev/null || return 1
  echo "$$" > "$LOCK/pid"
  # Updates queued at the last moment get a new process
  trap 'rm -f "$STATE/job"; rm -rf "$LOCK"; if [ -n "$(next_in_queue)" ]; then spawn_queue; fi' EXIT
  trap 'exit 1' INT TERM
  trap '' HUP
  # Leftovers of an update killed before it changed anything
  if [ ! -f "$TXN/armed" ]; then rm -rf "$TXN"; fi
}

require_lock() {
  if ! acquire_lock; then echo "entware-care: another job is running" >&2; exit 1; fi
}

# ── Packages ─────────────────────────────────────────────────────────────────

in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

is_group() { case "$1" in kee|entware|core) return 0 ;; esac; return 1; }

pkg_group() {
  if in_list "$1" "$KEE_PKGS"; then echo kee
  elif in_list "$1" "$CORE_PKGS"; then echo core
  else echo entware; fi
}

group_title() {
  case "$1" in kee) echo "Keenetic Extras" ;; core) echo "Entware core" ;; *) echo "Entware" ;; esac
}

# stdin: opkg list-upgradable ("name - old - new")
# stdout: group <tab> name <tab> old <tab> new
parse_upgradable() {
  local name old new
  awk '$2 == "-" && $4 == "-" { print $1, $3, $5 }' | while read -r name old new; do
    printf '%s\t%s\t%s\t%s\n' "$(pkg_group "$name")" "$name" "$old" "$new"
  done
}

# stdin: opkg --noaction upgrade; stdout: name <tab> old|- <tab> new <tab> url
parse_plan() {
  awk -v OFS='\t' '
    /^(Upgrading|Installing) / {
      name = $2; old = "-"
      if ($1 == "Upgrading") { old = $6; new = $8; sub(/\.\.\.$/, "", new) }
      else { new = $3; gsub(/[()]/, "", new) }
    }
    /^Downloading / && name != "" { print name, old, new, $2; name = "" }'
}

# Where the installed version can be downloaded from
# Args: $1 - name, $2 - old version, $3 - new version, $4 - URL of the new one
old_ipk_url() {
  local dir file
  dir="${4%/*}"
  file="${4##*/}"
  file="$1_$2${file#"$1_$3"}"
  if [ "$1" = "aggregate6" ]; then
    printf '%s/v%s/%s\n' "$AGGR6_RELEASES" "${2%-*}" "$file"
  elif [ "$(pkg_group "$1")" = "kee" ]; then
    case "$1" in
      keenetic-entware-extras) printf '%s/base-v%s/%s\n' "$KEE_RELEASES" "$2" "$file" ;;
      *) printf '%s/%s-v%s/%s\n' "$KEE_RELEASES" "$1" "$2" "$file" ;;
    esac
  else
    printf '%s/archive/%s\n' "$dir" "$file"
  fi
}

# Args: $1 - .ipk file; stdout: "name version"
ipk_id() {
  tar xzOf "$1" ./control.tar.gz 2>/dev/null | tar xzOf - ./control 2>/dev/null \
    | awk '/^Package:/ { p = $2 } /^Version:/ { v = $2 } END { print p, v }'
}

# opkg allows one copy at a time and refuses the others at once. Such a refusal
# must not look like an empty list or a failed installation: wait and repeat
opkg_run() {
  local rc i=0
  while :; do
    rc=0
    opkg "$@" 2> "$STATE/opkg.err" || rc=$?
    if [ "$i" -ge 60 ] || ! grep -q 'Could not lock' "$STATE/opkg.err"; then break; fi
    sleep 2; i=$((i + 2))
  done
  cat "$STATE/opkg.err" >&2
  rm -f "$STATE/opkg.err"
  return "$rc"
}

free_kb() { df -kP /opt | awk 'END { print $(NF-2) }'; }

# Sum of a field over the planned packages (package lists, bytes → KB)
# Args: $1 - field name
plan_kb() {
  local f
  for f in /opt/var/opkg-lists/*; do
    gunzip -c "$f" 2>/dev/null || cat "$f"
  done | awk -v field="$1:" -v plan="$TXN/plan" '
    BEGIN { while ((getline line < plan) > 0) { split(line, a, "\t"); want[a[1] " " a[3]] = 1 } }
    /^Package:/ { p = $2 } /^Version:/ { v = $2 } $1 == field { n = $2 }
    /^$/ { if ((p " " v) in want) { s += n; delete want[p " " v] } n = 0 }
    END { printf "%d", s / 1024 }'
}

# ── Health ───────────────────────────────────────────────────────────────────

# State of everything that should be running.
# stdout: "ok|fail <tab> name" per line; what the user turned off is skipped
probe() {
  local script pkg line rc init procs proc
  for script in "$BASE"/*/scripts/status.sh; do
    [ -f "$script" ] || continue
    pkg="${script#"$BASE"/}"; pkg="${pkg%%/*}"
    if [ "$pkg" = "entware-care" ]; then continue; fi
    rc=0
    line="$(/opt/bin/sh "$script" 2>/dev/null)" || rc=$?
    case "$(printf '%s\n' "$line" | head -n 1)" in
      *Disabled*) continue ;;
      *Alive*) rc=0 ;;
      *Fail*) rc=1 ;;
    esac
    if [ "$rc" -eq 0 ]; then printf 'ok\t%s\n' "$pkg"; else printf 'fail\t%s\n' "$pkg"; fi
  done
  # Entware services: scripts in the rc.func format
  for init in /opt/etc/init.d/S*; do
    if ! [ -x "$init" ] || ! grep -q '^ENABLED=yes' "$init" 2>/dev/null; then continue; fi
    procs="$(sed -n 's/^PROCS="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$init" | head -n 1)"
    for proc in $procs; do
      if pidof "$proc" >/dev/null 2>&1; then printf 'ok\t%s\n' "$proc"; else printf 'fail\t%s\n' "$proc"; fi
    done
  done
  # Second try: one lost packet is not a failure
  if nslookup "$DNS_TEST_HOST" >/dev/null 2>&1 \
     || { sleep 2; nslookup "$DNS_TEST_HOST" >/dev/null 2>&1; }; then printf 'ok\tDNS\n'; else printf 'fail\tDNS\n'; fi
}

# Wait until everything that worked before works again
# Args: $1 - "before" file. Sets: BROKEN (space-separated names)
verify() {
  local deadline
  deadline=$(($(cut -d. -f1 /proc/uptime) + VERIFY_TIMEOUT))
  while :; do
    probe > "$TXN/after"
    BROKEN="$(awk -F '\t' 'NR == FNR { if ($1 == "ok") up[$2] = 1; next }
      $1 == "ok" { delete up[$2] } END { for (n in up) printf "%s ", n }' "$1" "$TXN/after")"
    BROKEN="${BROKEN% }"
    if [ -z "$BROKEN" ]; then return 0; fi
    if [ "$(cut -d. -f1 /proc/uptime)" -ge "$deadline" ]; then return 1; fi
    sleep 5
  done
}

# Health for the WebUI and status.sh: "ok|warn|fail <tab> text <tab> hint"
write_health() {
  local bad stale
  probe > "$STATE/probe.tmp"
  {
    bad="$(awk -F '\t' '$1 == "fail" { printf "%s%s", s, $2; s = ", " }' "$STATE/probe.tmp")"
    if [ -n "$bad" ]; then printf 'fail\tNot working: %s\tDetails: kee-status --details\n' "$bad"
    else printf 'ok\tAll services are running\t\n'; fi

    if awk '/^Status:/ && / (unpacked|half-installed)$/ { f = 1 } END { exit !f }' /opt/lib/opkg/status; then
      printf 'warn\tSome packages are not fully installed\tRun: opkg configure\n'
    elif ! grep -q '^Package:' /opt/lib/opkg/status; then
      printf 'fail\tThe opkg package database is empty or damaged\t\n'
    fi

    # Libraries replaced on disk, but still used by running programs
    stale="$(grep -l '/opt/.*\.so.*(deleted)' /proc/[0-9]*/maps 2>/dev/null | wc -l)"
    if [ "$stale" -gt 0 ]; then
      printf 'warn\t%s running programs use old library versions\tRestart the router when convenient\n' "$stale"
    fi
  } | put health
  rm -f "$STATE/probe.tmp"
  write_configs
}

# ── New default settings (*-opkg), like etc-update in Gentoo ─────────────────

# opkg keeps a changed settings file and puts the new default next to it
find_configs() { find /opt/etc "$BASE" -type f -name '*-opkg' 2>/dev/null | sed 's/-opkg$//' | sort; }

# List for status.sh: file <tab> lines added <tab> lines removed by the new one
write_configs() {
  local file
  find_configs | while read -r file; do
    if [ ! -f "$file" ]; then continue; fi
    if cmp -s "$file" "$file-opkg"; then rm -f "$file-opkg"; continue; fi
    diff -U0 "$file" "$file-opkg" | awk -v OFS='\t' -v f="$file" '
      NR > 2 && /^\+/ { a++ } NR > 2 && /^-/ { d++ } END { print f, a + 0, d + 0 }'
  done | put configs
}

config_check() {
  # Only files from our own list: the name may come from the WebUI
  if [ -z "$1" ] || ! find_configs | grep -qxF "$1" || [ ! -f "$1" ]; then
    echo "No new default settings for: ${1:-?}" >&2; exit 1
  fi
}

# Both versions as seen by the user: changes are applied by number
config_sum() { cat "$1" "$1-opkg" | md5sum | cut -d' ' -f1; }

# Args: $1 - file, $2 - "json" for the WebUI
config_diff() {
  diff -U0 "$1" "$1-opkg" | awk -v json="${2:-}" -v sum="$(config_sum "$1")" '
    function esc(s,   n, i, part) {
      gsub(/[\\"]/, "\\\\&", s); n = split(s, part, "\t"); s = part[1]
      for (i = 2; i <= n; i++) s = s "\\t" part[i]
      gsub(/[\001-\037]/, "", s); return s
    }
    BEGIN { if (json) printf "{\"ok\":true,\"sum\":\"%s\",\"changes\":[", sum }
    NR <= 2 || /^\\/ { next }
    /^@@/ {
      n++; split(substr($2, 2), at, ",")
      if (json) printf "%s{\"id\":%d,\"line\":%d,\"lines\":[", (n > 1 ? "]}," : ""), n, at[1]
      else printf "\n  Change %d, line %d:\n", n, at[1]
      sep = ""; next
    }
    json { printf "%s\"%s\"", sep, esc($0); sep = ","; next }
    { print "    " $0 }
    END { if (json) print (n ? "]}" : "") "]}" }'
}

# Apply chosen changes of the new file to the current one
# Args: $1 - file, $2 - numbers "1,3"; stdout: merged text
config_merged() {
  diff -U0 "$1" "$1-opkg" | awk -v pick=",$2," '
    FNR == NR {
      if (FNR <= 2 || /^\\/) next
      if (/^@@/) {
        n++; on = index(pick, "," n ",")
        k = split(substr($2, 2), at, ","); len = (k > 1 ? at[2] : 1); start = at[1]
        # Nothing removed: the new lines go after line "start"
        pos = (len == 0 ? start + 1 : start)
        if (on) for (i = 0; i < len; i++) drop[start + i] = 1
      } else if (/^\+/ && on) add[pos] = add[pos] substr($0, 2) "\n"
      next
    }
    { printf "%s", add[FNR]; if (!(FNR in drop)) print; last = FNR }
    END { printf "%s", add[last + 1] }' - "$1"
}

# Args: $1 - keep|use|merge, $2 - file, $3 - change numbers for merge
config_apply() {
  local file="$2" copy old
  copy="$STATE/config-backup/$(local_date +%Y%m%d-%H%M%S)$(printf '%s' "$file" | tr / _)"
  mkdir -p "$STATE/config-backup"; chmod 700 "$STATE/config-backup"
  if ! cp -p "$file" "$copy" || ! cp -p "$file-opkg" "$copy-opkg"; then
    echo "Could not save a copy" >&2; exit 1
  fi
  # Two files per review, the names start with the time: keep the last 10
  find "$STATE/config-backup" -type f | sort -r | tail -n +21 | while IFS= read -r old; do rm -f "$old"; done
  # cat keeps the owner and mode of the current file
  case "$1" in
    use) cat "$copy-opkg" > "$file" ;;
    merge) config_merged "$file" "$3" > "$STATE/merged.tmp" && cat "$STATE/merged.tmp" > "$file" ;;
  esac || { cat "$copy" > "$file"; echo "Could not write $file" >&2; exit 1; }
  rm -f "$file-opkg" "$STATE/merged.tmp"
  if [ "$file" = "$CRON_FILE" ]; then
    # The new default has no jobs of our packages: keep them
    grep -F "$BASE/" "$copy" | while IFS= read -r line; do
      if ! grep -qxF "$line" "$file"; then add_line "$file" "$line"; fi
    done
  fi
  write_configs
  say "Settings $file: $1${3:+ $3}, both versions are saved in $copy"
  if [ "$1" != "keep" ]; then echo "Restart the service or the router to apply."; fi
}

# One file after another, with a question for each
configs_ask() {
  local file answer
  for file in $(find_configs); do
    if [ ! -f "$file" ]; then continue; fi
    printf '\n%s\n  "-" current lines, "+" new lines' "$file"
    config_diff "$file"
    printf '\n[k]eep current, take [n]ew, merge changes by number (1,3), [s]kip, [q]uit: '
    read -r answer < /dev/tty || return 0
    case "$answer" in
      k|K) config_apply keep "$file" ;;
      n|N) config_apply use "$file" ;;
      q|Q) return 0 ;;
      ''|*[!0-9,]*) echo "Skipped" ;;
      *) config_apply merge "$file" "$answer" ;;
    esac
  done
}

do_configs() {
  local action="${1:-}" file="${2:-}" pick="${3:-}" sum="${4:-}"
  case "$action" in
    ''|list)
      write_configs
      if [ ! -s "$STATE/configs" ]; then echo "No new default settings to review"; return 0; fi
      if [ -z "$action" ] && [ -t 0 ] && [ -t 1 ]; then configs_ask; return 0; fi
      awk -F '\t' '{ printf "%s  (new version: +%d -%d lines)\n", $1, $2, $3 }' "$STATE/configs" ;;
    diff)
      config_check "$file"
      if [ "$pick" = "--json" ]; then config_diff "$file" json; else config_diff "$file"; fi ;;
    keep|use|merge)
      config_check "$file"
      if [ "$action" = "merge" ]; then
        case "$pick" in ''|*[!0-9,]*) echo "Which changes? Example: merge $file 1,3" >&2; exit 2 ;; esac
      fi
      require_lock
      if [ -n "$sum" ] && [ "$sum" != "$(config_sum "$file")" ]; then
        echo "The file has changed meanwhile. Close it and review again." >&2; exit 1
      fi
      config_apply "$action" "$file" "$pick" ;;
    *) usage >&2; exit 2 ;;
  esac
}

# ── Side effects of updated packages ─────────────────────────────────────────

# Updated packages bring back files and daemons that our packages manage
# Args: $1 - space-separated package names
repair() {
  local pkg init
  # BusyBox wget must not shadow wget-ssl
  if [ -L /opt/usr/bin/wget ] && [ -x /opt/bin/wget ]; then
    case "$(readlink -f /opt/usr/bin/wget 2>/dev/null)" in
      *busybox*) ln -sf /opt/bin/wget /opt/usr/bin/wget ;;
    esac
  fi
  # Port 80 belongs to the Keenetic UI: webui keeps the stock nginx disabled
  if [ -e /opt/etc/init.d/S80nginx-webui ] && [ -x /opt/etc/init.d/S80nginx ]; then
    chmod -x /opt/etc/init.d/S80nginx
  fi
  # S37 puts S38smartdns away again if split DNS is turned off
  if [ -x /opt/etc/init.d/S37smartdns-conf ] && in_list smartdns "$1"; then
    /opt/etc/init.d/S37smartdns-conf start >> "$LOG_FILE" 2>&1 || true
  fi
  # Running daemons keep the old binary until restarted
  for pkg in $1; do
    [ -f "/opt/lib/opkg/info/$pkg.list" ] || continue
    # shellcheck disable=SC2013  # paths without spaces
    for init in $(grep '^/opt/etc/init.d/S' "/opt/lib/opkg/info/$pkg.list"); do
      if [ -x "$init" ]; then
        say "Restarting ${init##*/}"
        "$init" restart >> "$LOG_FILE" 2>&1 || true
      fi
    done
    case "$pkg" in
      nginx*)
        if [ -x /opt/etc/init.d/S80nginx-webui ]; then
          say "Restarting webui"
          /opt/etc/init.d/S80nginx-webui restart >> "$LOG_FILE" 2>&1 || true
        fi ;;
    esac
  done
}

# ── Check ────────────────────────────────────────────────────────────────────

# Packages pinned by the user (opkg flag hold) are not offered
refresh_list() {
  local list
  # Better the previous list than "no updates"
  if ! list="$(opkg_run list-upgradable 2>> "$LOG_FILE")"; then say "Could not read the list of updates"; return 0; fi
  printf '%s\n' "$list" | parse_upgradable | awk -F '\t' '
    NR == FNR { if ($0 ~ /^Package: /) p = substr($0, 10); if ($0 ~ /^Status: .*[ ,]hold[ ,]/) pin[p] = 1; next }
    !($2 in pin)' /opt/lib/opkg/status - | put upgradable
}

# Forget what is over: failed versions that are not offered any more and the
# results of updates when there is nothing left to do about it
forget_old() {
  local target state message
  if [ -f "$STATE/held" ]; then
    awk -F '\t' 'NR == FNR { new[$2 " " $4] = 1; next } $0 in new' "$STATE/upgradable" "$STATE/held" | put held
    if [ ! -s "$STATE/held" ]; then rm -f "$STATE/held"; fi
  fi
  if [ ! -s "$STATE/results" ]; then return 0; fi
  while IFS="$TAB" read -r target state message; do
    case "$state" in
      rolled_back) if [ ! -f "$STATE/held" ]; then continue; fi ;;
      failed) if [ ! -f "$TXN/armed" ] && ! grep -q '^fail' "$STATE/health"; then continue; fi ;;
      *) continue ;;
    esac
    printf '%s\t%s\t%s\n' "$target" "$state" "$message"
  done < "$STATE/results" | put results
}

# opkg waits for a silent repository forever. Stop its download after a minute:
# opkg goes on to the next repository
opkg_update() {
  local pid child last="" same=0
  opkg_run update > "$STATE/update.out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 1
    # $pid is our subshell, its child is opkg, and the child of opkg is wget
    child="$(cat /proc/[0-9]*/stat 2>/dev/null | awk -v job="$pid" '
      { parent[$1] = $4 } END { for (p in parent) if ((parent[p] in parent) && parent[parent[p]] == job) print p }')"
    if [ -n "$child" ] && [ "$child" = "$last" ]; then same=$((same + 1)); else same=0; fi
    last="$child"
    if [ "$same" -ge 60 ]; then kill "$child" 2>/dev/null || true; same=0; fi
  done
}

# Args: $1 - "update" if this is the first step of an update
# Returns 1 if no repository answered
do_check() {
  say "Checking for updates"
  set_job check
  local dead alive why="the repositories did not answer"
  opkg_update
  cat "$STATE/update.out" >> "$LOG_FILE"
  dead="$(sed -n 's/^\*\*\* Failed to download the package list from \(.*\)\/Packages.*/\1/p' "$STATE/update.out" | tr '\n' ' ')"
  alive="$(grep -c '^Updated list of' "$STATE/update.out" || true)"
  if grep -q 'Could not lock' "$STATE/update.out"; then why="opkg is busy"; fi
  rm -f "$STATE/update.out"
  if [ "$alive" -eq 0 ]; then
    echo "Could not check for updates: $why" | put check_error
    say "Could not check for updates: $why"
    write_health
    return 1
  fi
  # One dead repository must not block updates from the others
  if [ -n "$dead" ]; then
    echo "Repository did not answer: ${dead% }" | put check_error
    say "Repository did not answer: ${dead% }"
  else rm -f "$STATE/check_error"; fi
  refresh_list
  date +%s | put last_check
  write_health
  if [ "${1:-}" != "update" ]; then forget_old; fi
  say "Updates available: $(wc -l < "$STATE/upgradable")"
}

# ── Update ───────────────────────────────────────────────────────────────────

# Stop before anything was changed on the router
give_up() {
  rm -rf "$TXN"
  set_result not_started "Update not started: $1"
  return 1
}

download_old() {
  local name old new url file
  mkdir -p "$TXN/old"
  while IFS="$TAB" read -r name old new url; do
    if [ "$old" = "-" ]; then continue; fi
    url="$(old_ipk_url "$name" "$old" "$new" "$url")"
    file="$TXN/old/${name}_$old.ipk"
    say "Saving the current version: $name $old"
    if ! curl -fsSL --connect-timeout 15 --max-time 600 --retry 2 -o "$file" "$url" 2>> "$LOG_FILE" \
       || [ "$(ipk_id "$file")" != "$name $old" ]; then
      say "Not available: $url"
      return 1
    fi
  done < "$TXN/plan"
}

# Plain copies: BusyBox tar on Entware cannot create archives
backup_configs() {
  local dir
  for dir in /opt/etc "$BASE"/*/config; do
    if [ ! -d "$dir" ]; then continue; fi
    mkdir -p "$TXN/conf$dir" && cp -a "$dir/." "$TXN/conf$dir/" 2>> "$LOG_FILE" || return 1
  done
}

restore_configs() { cp -af "$TXN/conf/opt/." /opt/ 2>> "$LOG_FILE"; }

# Append a line; the file may have no newline at the end
add_line() {
  if [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ]; then echo >> "$1"; fi
  printf '%s\n' "$2" >> "$1"
}

# Copy of this script for the time of the update
make_runner() {
  mkdir -p "$TXN/run/lib" "$TXN/run/entware-care/scripts" "$TXN/run/entware-care/config"
  cp "$SCRIPT_DIR/../../lib/common.sh" "$TXN/run/lib/"
  cp "$SCRIPT_DIR/entware-care.sh" "$TXN/run/entware-care/scripts/"
  cp "$SCRIPT_DIR/../config/"*.conf "$TXN/run/entware-care/config/"
}

# Rollback timer: a crontab line that exists only while an update is
# unconfirmed. (`at` and /opt/etc/cron.d do not work on Keenetic Entware.)
arm_timer() {
  pidof cron >/dev/null 2>&1 || return 1
  drop_timer
  add_line "$CRON_FILE" "* * * * * root /opt/bin/sh $TXN/run/entware-care/scripts/entware-care.sh rollback --timer >/dev/null 2>&1"
}

drop_timer() {
  if [ -f "$CRON_FILE" ]; then sed -i '/entware-care\.sh rollback --timer/d' "$CRON_FILE"; fi
}

disarm() {
  rm -f "$TXN/armed"
  drop_timer
  sync
}

# Args: $1 - group (kee|entware|core), $2 - "auto" for the scheduled run,
#       $3 - only these packages of the group (space-separated)
do_update() {
  local group="$1" mode="${2:-}" only="${3:-}" list="" name old new url need free grp count
  if [ -f "$TXN/armed" ]; then
    say "An unfinished update is found, restoring first"
    do_rollback "the previous update was interrupted" || return 1
  fi
  TARGET="${only:-$group}"
  rm -rf "$TXN"; mkdir -p "$TXN/new"; chmod 700 "$TXN"
  echo "$TARGET" > "$TXN/target"
  set_job prepare
  while IFS="$TAB" read -r grp name old new; do
    if [ "$grp" != "$group" ]; then continue; fi
    if [ -n "$only" ] && ! in_list "$name" "$only"; then continue; fi
    if [ "$mode" = "auto" ] && grep -qxF "$name $new" "$STATE/held" 2>/dev/null; then
      say "Skipped, this version failed before: $name $new"
      continue
    fi
    list="$list $name"
  done < "$STATE/upgradable"
  list="${list# }"
  if [ -z "$list" ]; then
    rm -rf "$TXN"
    say "${only:-$(group_title "$group")}: nothing to update"
    return 0
  fi
  say "Update $(group_title "$group"): $list"
  # The previous result of this target is over
  other_results "$TARGET" "" | put results

  # shellcheck disable=SC2086  # word splitting is intended
  opkg_run --noaction upgrade $list > "$TXN/plan.txt" 2>> "$LOG_FILE" || true
  parse_plan < "$TXN/plan.txt" > "$TXN/plan"
  # Rollback cannot bring back a package that the update removes
  if grep -q '^Removing ' "$TXN/plan.txt"; then
    give_up "it would remove packages: $(awk '/^Removing / { print ($2 == "package" ? $3 : $2) }' "$TXN/plan.txt" | tr '\n' ' ')"
    return 1
  fi
  for name in $list; do
    grep -q "^$name$TAB" "$TXN/plan" || { give_up "opkg cannot plan the update of $name"; return 1; }
  done
  if [ "$group" != "core" ]; then
    for name in $CORE_PKGS; do
      if grep -q "^$name$TAB" "$TXN/plan"; then give_up "update Entware core first ($name)"; return 1; fi
    done
  fi

  # Old and new .ipk + unpacked files + configs
  need=$(($(plan_kb Size) * 2 + $(plan_kb Installed-Size) + $(du -sk /opt/etc | cut -f1) + 2048))
  free="$(free_kb)"
  if [ "$free" -lt "$need" ]; then
    give_up "not enough space on /opt: $(format_size_kb "$need") needed, $(format_size_kb "$free") free"; return 1
  fi

  probe > "$TXN/before"
  if [ "$mode" = "auto" ] && grep -q '^fail' "$TXN/before"; then
    give_up "not working even before the update: $(awk -F '\t' '$1 == "fail" { printf "%s%s", s, $2; s = ", " }' "$TXN/before")"
    return 1
  fi

  set_job download
  download_old || { give_up "could not save the current versions for rollback"; return 1; }
  # shellcheck disable=SC2086
  logged opkg_run --cache "$TXN/new" --download-only upgrade $list || true
  while IFS="$TAB" read -r name old new url; do
    if [ ! -s "$TXN/new/${url##*/}" ]; then give_up "could not download $name $new"; return 1; fi
  done < "$TXN/plan"
  backup_configs || { give_up "could not back up the settings"; return 1; }
  make_runner
  # A busy opkg would refuse the installation and look like a bad update
  opkg_run list-installed > /dev/null 2>&1 || { give_up "opkg is busy, try again later"; return 1; }

  # From here on the router changes; "armed" = roll back unless confirmed
  date +%s > "$TXN/armed"
  if ! arm_timer; then
    rm -f "$TXN/armed"
    give_up "could not set the rollback timer: cron is not running"; return 1
  fi
  sync
  say "Rollback timer is set"

  set_job install
  # shellcheck disable=SC2086
  logged opkg_run --cache "$TXN/new" upgrade $list || true
  while IFS="$TAB" read -r name old new url; do
    if [ "$(installed_pkg_version "$name")" != "$new" ]; then
      hold_versions
      do_rollback "$name $new was not installed"
      return 1
    fi
  done < "$TXN/plan"

  set_job verify
  repair "$(cut -f1 "$TXN/plan" | tr '\n' ' ')"
  if ! verify "$TXN/before"; then
    hold_versions
    do_rollback "stopped working after the update: $BROKEN"
    return 1
  fi

  disarm
  count="$(wc -l < "$TXN/plan" | tr -d ' ')"
  # A version that works now is not held any more
  if [ -f "$STATE/held" ]; then
    awk -F '\t' 'NR == FNR { ok[$1 " " $3] = 1; next } !($0 in ok)' "$TXN/plan" "$STATE/held" | put held
  fi
  printf '%s\t%s\n' "$(date +%s)" "$count" | put last_update
  rm -rf "$TXN"
  refresh_list
  write_health
  if [ -n "$only" ]; then set_result "done" "Updated: $list"
  else set_result "done" "$(group_title "$group"): packages updated: $count"; fi
}

# A fresh list is not downloaded again: several updates may go in a row
# Args: $1 - group, $2 - only these packages
run_update() {
  local age=-1
  TARGET="${2:-$1}"
  if [ -s "$STATE/last_check" ] && [ ! -f "$STATE/check_error" ]; then
    age=$(($(date +%s) - $(cat "$STATE/last_check")))
  fi
  if [ "$age" -ge 0 ] && [ "$age" -lt 600 ]; then
    set_job prepare
    refresh_list
  elif ! do_check update; then
    set_result not_started "Update not started: $(cat "$STATE/check_error")"
    return 1
  fi
  do_update "$1" "" "${2:-}"
}

# ── Queue: updates started while another job is running ──────────────────────
# opkg works on one update at a time.

queue_add() {
  local running=""
  clear_dead_job
  if lock_alive; then running="$(cut -f2 "$STATE/job" 2>/dev/null || true)"; fi
  mkdir -p "$QUEUE"
  if [ "$running" != "$1" ] && [ ! -e "$QUEUE/$1" ]; then : > "$QUEUE/$1"; fi
  if ! lock_alive; then spawn_queue; fi
}

run_queue() {
  local target
  while :; do
    target="$(next_in_queue)"
    if [ -z "$target" ]; then return 0; fi
    # The job is visible before the target leaves the queue
    TARGET="$target"; set_job prepare
    rm -f "$QUEUE/$target"
    if is_group "$target"; then run_update "$target" || true
    else run_update "$(pkg_group "${target%% *}")" "$target" || true; fi
    # The rollback did not work: nothing more may be changed
    if [ -f "$TXN/armed" ]; then rm -rf "$QUEUE"; fi
  done
}

hold_versions() {
  { cat "$STATE/held" 2>/dev/null || true; awk -F '\t' '{ print $1 " " $3 }' "$TXN/plan"; } | sort -u | put held
}

# ── Rollback ─────────────────────────────────────────────────────────────────

# Safe to repeat: if interrupted, the next boot starts it again
# Args: $1 - reason
do_rollback() {
  local reason="$1" name old new url files="" added="" names wrong=""
  TARGET="$(cat "$TXN/target" 2>/dev/null)" || TARGET="-"
  say "Rolling back: $reason"
  set_job rollback "Reason: $reason"
  while IFS="$TAB" read -r name old new url; do
    if [ "$old" = "-" ]; then
      added="$added $name"
    elif [ "$(installed_pkg_version "$name")" != "$old" ]; then
      files="$files $TXN/old/${name}_$old.ipk"
    fi
  done < "$TXN/plan"

  # Only --force-downgrade: --force-reinstall removes packages first
  # shellcheck disable=SC2086
  if [ -n "$files" ]; then logged opkg_run install --force-downgrade $files || true; fi
  # shellcheck disable=SC2086
  if [ -n "$added" ]; then logged opkg_run remove $added || true; fi
  # After the packages: their postinst scripts change settings too
  restore_configs || say "Some settings could not be restored"
  # The restored crontab has no timer yet
  arm_timer || true
  # New default settings of the versions that are gone
  find_configs | while read -r name; do
    if [ ! -e "$TXN/conf$name-opkg" ]; then rm -f "$name-opkg"; fi
  done
  names="$(cut -f1 "$TXN/plan" | tr '\n' ' ')"
  repair "$names"

  while IFS="$TAB" read -r name old new url; do
    if [ "$old" != "-" ] && [ "$(installed_pkg_version "$name")" != "$old" ]; then wrong="$wrong $name"; fi
  done < "$TXN/plan"
  if [ -n "$wrong" ]; then
    # Keep the saved packages: tried again after a reboot, by the daily run or
    # by `entware-care rollback`, but not every minute
    drop_timer
    refresh_list; write_health
    set_result failed "Rollback did not work for:$wrong. Restart the router to try again. Reason of the rollback: $reason"
    return 1
  fi
  if ! verify "$TXN/before"; then
    disarm; refresh_list; write_health
    set_result failed "Previous versions are restored, but still not working: $BROKEN"
    return 1
  fi
  disarm
  rm -rf "$TXN"
  refresh_list
  write_health
  set_result rolled_back "Previous versions are restored, everything works. Reason: $reason"
}

# Restore after an update that was killed or hangs
# Args: $1 - reason
recover() {
  require_lock
  # It may have finished just before we took the lock
  if [ ! -f "$TXN/armed" ]; then exit 0; fi
  hold_versions
  do_rollback "$1"
}

# Called by cron every minute while an update is not confirmed
timer_rollback() {
  local age
  if [ ! -f "$TXN/armed" ]; then drop_timer; exit 0; fi
  # After a reboot the services need time to start
  if [ "$(cut -d. -f1 /proc/uptime)" -lt 180 ]; then exit 0; fi
  # opkg may outlive the job that started it
  if lock_alive || pidof opkg >/dev/null 2>&1; then
    # Slow is not hung: opkg may need many minutes on old routers
    age=$(($(date +%s) - $(cat "$TXN/armed")))
    if [ "$age" -lt $((HANG_MIN * 60)) ]; then exit 0; fi
    say "The update hangs, stopping it"
    killall opkg 2>/dev/null || true
    if lock_alive; then kill -9 "$(cat "$LOCK/pid")" 2>/dev/null || true; fi
    sleep 2
  fi
  recover "the update was interrupted"
}

# ── Schedule ─────────────────────────────────────────────────────────────────

# (Re)write the crontab line; the random minute is kept. It fires every hour
# and is_update_hour picks the right one: cron does not know the local time.
do_schedule() {
  local minute
  minute="$(awk '/entware-care\.sh auto/ { print $1; exit }' "$CRON_FILE" 2>/dev/null)"
  if [ -z "$minute" ]; then minute="$(awk 'BEGIN { srand(); printf "%d", rand() * 60 }')"; fi
  if [ -f "$CRON_FILE" ]; then sed -i '/entware-care\.sh auto/d' "$CRON_FILE"; fi
  add_line "$CRON_FILE" "$minute * * * * root $SELF auto >/dev/null 2>&1"
}

is_update_hour() {
  local hour
  hour="$(local_date +%H)"
  [ "${hour#0}" = "${UPDATE_HOUR#0}" ]
}

# Half a day of slack: the run never starts at exactly the same second.
# A date in the future means the clock was wrong: do not wait for it.
is_install_day() {
  local last age
  last="$(cat "$STATE/last_auto" 2>/dev/null || true)"
  if [ -z "$last" ]; then return 0; fi
  age=$(($(date +%s) - last))
  [ "$age" -lt 0 ] || [ "$age" -ge $((AUTO_EVERY_DAYS * 86400 - 43200)) ]
}

do_auto() {
  local group started failed=""
  started="$(date +%s)"
  do_check || return 0
  if [ ! -f "$STATE/auto" ]; then return 0; fi
  if ! is_install_day; then
    say "Not the day to install updates: every $AUTO_EVERY_DAYS days"
    return 0
  fi
  # Separate groups: a failure in one does not touch the other
  # Core first: new versions of the others may need it
  for group in core kee entware; do
    if [ -f "$TXN/armed" ]; then return 0; fi
    if in_list "$group" "$AUTO_GROUPS"; then do_update "$group" auto || failed=1; fi
  done
  # After a failure the next night is an installation day again
  if [ -z "$failed" ]; then echo "$started" | put last_auto; fi
}

# ── Main ─────────────────────────────────────────────────────────────────────

usage() {
  cat <<USAGE
Usage: entware-care <command>

  status [--json]             updates, last result and health
  check                       refresh the list of updates and check health
  update PACKAGE...           update only these packages
  update [kee|entware|core]   update a group of packages (default: kee)
                                kee      Keenetic Extras packages
                                entware  Entware packages
                                core     libc, busybox, opkg: rollback may fail
  configs                     review new default settings after updates
  configs list
  configs diff FILE           numbered changes of the new version
  configs keep|use FILE       keep the current file / take the new one
  configs merge FILE 1,3      take only these changes
  rollback                    restore the versions before an unfinished update
  enable | disable            automatic updates on / off
  dismiss [TARGET]            hide the results of updates; an update that waits
                              for its turn is cancelled
  log                         show the log

  --background                with check/update: return at once; updates started
                              during another one wait for their turn
USAGE
}

# Start ourselves detached. The WebUI calls this from nginx, which may be
# restarted by the update: inherited sockets are closed, HUP is ignored.
background() {
  (
    trap '' HUP
    exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-
    exec /opt/bin/sh "$SELF" "$@" < /dev/null > /dev/null 2>&1
  ) &
}

spawn_queue() { background queue; }

# Run a job detached and show its log. A lost SSH session (dropbear itself may
# be updated) or Ctrl+C must not break an update halfway.
follow() {
  local job tailer rc=0
  if lock_alive; then echo "entware-care: another job is running" >&2; exit 1; fi
  trim_log
  : >> "$LOG_FILE"
  ( trap '' HUP INT; exec /opt/bin/sh "$SCRIPT_DIR/entware-care.sh" "$@" --quiet < /dev/null > /dev/null 2>&1 ) &
  job=$!
  tail -n 0 -f "$LOG_FILE" &
  tailer=$!
  # shellcheck disable=SC2064  # expand now
  trap "kill $tailer 2>/dev/null; echo; echo 'The job continues in the background: entware-care status'; exit 130" INT TERM
  wait "$job" || rc=$?
  sleep 1  # let tail print the last lines
  kill "$tailer" 2>/dev/null || true
  exit "$rc"
}

main() {
  local cmd="${1:-status}" arg="${2:-}" bg="" group="kee" only=""
  mkdir -p "$STATE" "${LOG_FILE%/*}"
  case " $* " in *" --background "*) bg=1 ;; esac
  case " $cmd $* " in *" --quiet "*|*" auto "*|*" boot "*|*" --timer "*) VERBOSE="" ;; esac
  case "$arg" in --background|--quiet) arg="" ;; esac
  case "$cmd" in
    status) shift || true; exec /opt/bin/sh "$SCRIPT_DIR/status.sh" "$@" ;;
    check)
      if [ -n "$bg" ]; then
        if lock_alive; then echo "Another job is running" >&2; exit 1; fi
        set_job check; background check --quiet; exit 0
      fi
      require_lock; trim_log; do_check ;;
    update)
      shift || true
      for arg in "$@"; do
        case "$arg" in
          --background|--quiet) ;;
          kee|entware|core) group="$arg" ;;
          -*|*[!A-Za-z0-9.+_-]*) usage >&2; exit 2 ;;
          *)
            if [ -n "$only" ] && [ "$(pkg_group "$arg")" != "$group" ]; then
              echo "Update them separately: ${only% } and $arg belong to different groups" >&2; exit 2
            fi
            group="$(pkg_group "$arg")"; only="$only$arg " ;;
        esac
      done
      only="${only% }"
      if [ -n "$bg" ]; then queue_add "${only:-$group}"; exit 0; fi
      # shellcheck disable=SC2086  # names without spaces
      if [ -n "$VERBOSE" ]; then follow update ${only:-$group}; fi
      require_lock; trim_log
      run_update "$group" "$only" ;;
    queue)
      acquire_lock || exit 0  # the running job takes the queue when it is done
      VERBOSE=""; trim_log; run_queue ;;
    auto)
      if ! is_update_hour; then exit 0; fi
      require_lock; trim_log; do_auto ;;
    rollback)
      if [ "$arg" = "--timer" ]; then timer_rollback; exit $?; fi
      if [ ! -f "$TXN/armed" ]; then echo "Nothing to roll back"; exit 0; fi
      if [ -n "$VERBOSE" ]; then follow rollback; fi
      require_lock; do_rollback "requested by the user" ;;
    boot)
      if [ ! -f "$TXN/armed" ]; then
        # The saved health is from before the restart
        require_lock; write_health; exit 0
      fi
      # Power loss or reboot in the middle of an update
      recover "the router was restarted during the update" ;;
    configs) shift; do_configs "$@" ;;
    enable) : > "$STATE/auto"; do_schedule; echo "Automatic updates are on" ;;
    disable) rm -f "$STATE/auto"; echo "Automatic updates are off" ;;
    dismiss)
      shift
      if [ $# -eq 0 ]; then rm -f "$STATE/results"; exit 0; fi
      rm -f "$QUEUE/$*"
      if [ -f "$STATE/results" ]; then awk -F '\t' -v t="$*" '$1 != t' "$STATE/results" | put results; fi ;;
    schedule) do_schedule ;;
    log) tail -n "${arg:-100}" "$LOG_FILE" ;;
    -h|--help|help) usage ;;
    *) usage >&2; exit 2 ;;
  esac
}

main "$@"; exit $?
