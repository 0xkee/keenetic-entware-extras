#!/bin/sh
# Unit tests for the text parsing in entware-care (no opkg, no router).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

# Load the functions without running main
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
sed -e '/^main "\$@"/d' -e "s|^SCRIPT_DIR=.*|SCRIPT_DIR='$ROOT/entware-care/scripts'|" \
    -e "s|/opt/etc/init.d/S\*|$TMP/init.d/S*|" -e 's|/opt/bin/sh "|sh "|' \
    "$ROOT/entware-care/scripts/entware-care.sh" > "$TMP/care.sh"
# shellcheck disable=SC1091
. "$TMP/care.sh"
T=$(printf '\t')

assert_eq 'groups' 'kee core entware' "$(pkg_group webui) $(pkg_group libc) $(pkg_group curl)"
assert_eq 'upgradable list' "entware${T}curl${T}8.15.0-2${T}8.23.0-1" \
    "$(printf 'curl - 8.15.0-2 - 8.23.0-1\nnoise line\n' | parse_upgradable)"
# opkg refuses a second copy: twice busy, then it answers
# shellcheck disable=SC2034,SC2329  # used by the sourced functions
{
STATE="$TMP"; echo 0 > "$TMP/calls"
sleep() { :; }
opkg() {
  echo $(($(cat "$TMP/calls") + 1)) > "$TMP/calls"
  if [ "$(cat "$TMP/calls")" -lt 3 ]; then echo ' * opkg_conf_load: Could not lock /opt/tmp/opkg.lock' >&2; return 255; fi
  echo 'curl - 1 - 2'
}
assert_eq 'busy opkg: wait and repeat' 'curl - 1 - 2' "$(opkg_run list-upgradable 2>/dev/null)"
opkg() { echo ' * Could not lock' >&2; return 255; }
echo old > "$TMP/upgradable"; LOG_FILE="$TMP/log"
refresh_list > /dev/null
assert_eq 'opkg stays busy: the previous list is kept' 'old' "$(cat "$TMP/upgradable")"
}
unset -f opkg sleep

assert_eq 'plan: upgrade and new dependency' "curl${T}1-1${T}2-1${T}http://h/f/curl_2-1_a.ipk
libx${T}-${T}3${T}http://h/f/libx_3_a.ipk" "$(parse_plan <<'P'
Upgrading curl on root from 1-1 to 2-1...
Downloading http://h/f/curl_2-1_a.ipk
Installing libx (3) to root...
Downloading http://h/f/libx_3_a.ipk
P
)"
assert_eq 'old Entware package' 'http://h/f/archive/curl_1-1_mipsel_kn.ipk' "$(old_ipk_url curl 1-1 2-1 http://h/f/curl_2-1_mipsel_kn.ipk)"
assert_eq 'old base package' "$KEE_RELEASES/base-v0.1.0/keenetic-entware-extras_0.1.0_all.ipk" \
    "$(old_ipk_url keenetic-entware-extras 0.1.0 0.2.0 http://k/dev/keenetic-entware-extras_0.2.0_all.ipk)"
assert_eq 'old kee package' "$KEE_RELEASES/webui-v0.1.0/webui_0.1.0_all.ipk" "$(old_ipk_url webui 0.1.0 0.2.0 http://k/dev/webui_0.2.0_all.ipk)"
assert_eq 'old aggregate6' "$AGGR6_RELEASES/v0.3.0/aggregate6_0.3.0-1_mipsel-3.4.ipk" \
    "$(old_ipk_url aggregate6 0.3.0-1 0.3.1-1 http://a/aggregate6_0.3.1-1_mipsel-3.4.ipk)"

ROUTER_TZ='XXX-3'
# shellcheck disable=SC2034  # used by is_update_hour
UPDATE_HOUR=$(TZ='XXX-3' date +%H)
assert_eq 'update hour is local' 'yes' "$(is_update_hour && echo yes)"
# shellcheck disable=SC2034
ROUTER_TZ='XXX-5'
assert_eq 'other hour is skipped' 'no' "$(is_update_hour || echo no)"

# Installation days
# shellcheck disable=SC2034  # used by is_run_day
CHECK_EVERY_DAYS=7
run_day() { is_run_day && echo yes || echo no; }
rm -f "$TMP/last_auto"
assert_eq 'run day: never ran' 'yes' "$(run_day)"
echo $(($(date +%s) - 6 * 86400)) > "$TMP/last_auto"
assert_eq 'run day: 6 of 7 days' 'no' "$(run_day)"
echo $(($(date +%s) - 7 * 86400 + 60)) > "$TMP/last_auto"
assert_eq 'run day: a minute less than 7 days' 'yes' "$(run_day)"
echo $(($(date +%s) + 86400)) > "$TMP/last_auto"
assert_eq 'run day: date in the future' 'yes' "$(run_day)"

# The automatic run: what it installs, when the date is saved
# shellcheck disable=SC2329  # used by do_auto
{
do_check() { [ "$CHECK" != dead ]; }
do_update() { echo "$1" >> "$TMP/ran"; [ "$1" != "$BAD" ]; }
}
auto_run() { : > "$TMP/ran"; do_auto > /dev/null; tr '\n' ' ' < "$TMP/ran"; }
# shellcheck disable=SC2034
AUTO_GROUPS="kee entware" TXN="$TMP/txn"
rm -f "$TMP/last_auto"
BAD=kee CHECK=ok
assert_eq 'auto: failure does not stop the other group' 'kee entware ' "$(auto_run)"
assert_eq 'auto: failure, the date is not saved' 'no' "$([ -f "$TMP/last_auto" ] && echo yes || echo no)"
BAD=""
assert_eq 'auto: tried again' 'kee entware ' "$(auto_run)"
assert_eq 'auto: success, the date is saved' 'no' "$(run_day)"

rm -f "$TMP/last_auto"; AUTO_GROUPS=""
assert_eq 'auto: only check, the date is saved' ' no' "$(auto_run) $(run_day)"
rm -f "$TMP/last_auto"; CHECK=dead
assert_eq 'auto: no repository answered, tried again' ' yes' "$(auto_run) $(run_day)"
CHECK=ok; echo x > "$TMP/check_error"
assert_eq 'auto: one repository did not answer, tried again' ' yes' "$(auto_run) $(run_day)"
rm -f "$TMP/check_error"

# Upgrade from 0.2.0: the old switch (file auto) meant only the installation
BASE="$TMP/old" CFG="$TMP/old/entware-care/config/config.conf"
mkdir -p "${CFG%/*}"
# Args: files that exist; stdout: AUTO_GROUPS, mode, lines of config.conf
migrated() { rm -f "$TMP/mode" "$TMP/auto" "$TMP/last_check"; for f in "$@"; do : > "$TMP/$f"; done
  migrate_mode; echo "[$AUTO_GROUPS] $(cat "$TMP/mode") $(tr '\n' ';' < "$CFG" 2>/dev/null)"; }
assert_eq 'upgrade: it was on, still installs' '[kee entware] on AUTO_GROUPS="kee entware";' "$(migrated auto last_check)"
printf 'UPDATE_HOUR=3\nAUTO_GROUPS=kee\n' > "$CFG"; AUTO_GROUPS=kee
assert_eq 'upgrade: the choice stays' '[kee] on UPDATE_HOUR=3;AUTO_GROUPS=kee;' "$(migrated auto last_check)"
assert_eq 'upgrade: it was off, only checks' '[] on UPDATE_HOUR=3;' "$(migrated last_check)"
printf 'AUTO_GROUPS=kee\n' > "$CFG"
assert_eq 'upgrade: done once' 'off AUTO_GROUPS=kee' "$(: > "$TMP/last_check"; echo off > "$TMP/mode"; migrate_mode; cat "$TMP/mode" "$CFG" | tr '\n' ' ' | sed 's/ $//')"

# ── Channel ──
OPKG_CONF="$TMP/opkg.conf" OPKG_LISTS="$TMP/lists" OPKG_DB="$TMP/db"
mkdir -p "$OPKG_LISTS"
cat > "$OPKG_CONF" <<C
src/gz entware http://bin.entware.net/mipselsf-k3.4/dev
src/gz kee $KEE_FEED/dev
src/gz aggr6 $AGGR6_FEED/dev/mipsel-3.4
dest root /
C
assert_eq 'channel: read' 'dev' "$(get_channel)"
assert_eq 'channel: only our repositories change' "src/gz entware http://bin.entware.net/mipselsf-k3.4/dev
src/gz kee $KEE_FEED/stable
src/gz aggr6 $AGGR6_FEED/stable/mipsel-3.4
dest root /" "$(conf_with_channel stable < "$OPKG_CONF")"
echo 'src/gz kee http://mirror/dev' > "$TMP/other.conf"
assert_eq 'channel: other repository is not touched' 'src/gz kee http://mirror/dev' "$(conf_with_channel stable < "$TMP/other.conf")"
OPKG_CONF="$TMP/other.conf"
assert_eq 'channel: other repository has no channel' '' "$(get_channel)"
OPKG_CONF="$TMP/opkg.conf"
# shellcheck disable=SC2329  # used by switch_channel
curl() { return 22; }
cp "$OPKG_CONF" "$TMP/conf.before"
assert_eq 'channel: no answer' 'refused' "$(switch_channel stable > /dev/null 2>&1 || echo refused)"
assert_eq 'channel: no answer, opkg.conf is the same' '' "$(cmp "$OPKG_CONF" "$TMP/conf.before" 2>&1)"
unset -f curl
conf_with_channel stable < "$TMP/conf.before" > "$OPKG_CONF"

# Args: name version depends [status]
db_pkg() { printf 'Package: %s\nVersion: %s\nDepends: %s\nStatus: install %s installed\n\n' "$1" "$2" "$3" "${4:-user}"; }
feed_pkg() { printf 'Package: %s\nVersion: %s\nDepends: %s\nFilename: %s_%s_all.ipk\n\n' "$1" "$2" "$3" "$1" "$2"; }
{ db_pkg cron 1 ''
  db_pkg keenetic-entware-extras 0.24.0 cron
  db_pkg webui 0.10.0 'keenetic-entware-extras (>= 0.21.1)'
  db_pkg sys-tune 0.3.1 'keenetic-entware-extras (>= 0.21.0)'
  db_pkg aggregate6 0.3.1-1 ''
  db_pkg entware-care 0.1.0 'keenetic-entware-extras (>= 0.24.0), cron'; } > "$OPKG_DB"
{ feed_pkg keenetic-entware-extras 0.23.0 cron
  feed_pkg webui 0.9.0 'keenetic-entware-extras (>= 0.21.1)'
  feed_pkg sys-tune 0.3.0 'keenetic-entware-extras (>= 0.21.0)'; } | gzip > "$OPKG_LISTS/kee"
feed_pkg aggregate6 0.3.1-1 '' | gzip > "$OPKG_LISTS/aggr6"
ahead() { feed_packages | find_ahead | tr '\t' ' ' | cut -d' ' -f2-5; }
assert_eq 'ahead: what a kept package needs is kept too' 'keenetic-entware-extras 0.24.0 0.23.0 keep
webui 0.10.0 0.9.0 back
sys-tune 0.3.1 0.3.0 back
entware-care 0.1.0 - keep' "$(ahead)"

write_ahead
# shellcheck disable=SC2329  # used by do_downgrade
apply_plan() { cp "$TXN/plan" "$TMP/plan"; echo "$1" >> "$TMP/plan"; }
do_downgrade > /dev/null
assert_eq 'downgrade: plan' "webui${T}0.10.0${T}0.9.0${T}$KEE_FEED/stable/webui_0.9.0_all.ipk
sys-tune${T}0.3.1${T}0.3.0${T}$KEE_FEED/stable/sys-tune_0.3.0_all.ipk
back" "$(cat "$TMP/plan")"
do_downgrade sys-tune > /dev/null
assert_eq 'downgrade: only one package' "sys-tune${T}0.3.1${T}0.3.0${T}$KEE_FEED/stable/sys-tune_0.3.0_all.ipk
back" "$(cat "$TMP/plan")"
assert_eq 'downgrade: target with a package' 'downgrade sys-tune' "$TARGET"
refusal() { do_downgrade "$1" > /dev/null || cut -f3 "$TMP/results" | tail -n 1; }
assert_eq 'downgrade: not in stable' 'Versions are not changed: entware-care is not in stable yet' "$(refusal entware-care)"
assert_eq 'downgrade: needed by another package' 'Versions are not changed: keenetic-entware-extras 0.24.0 is needed by entware-care' "$(refusal keenetic-entware-extras)"
assert_eq 'downgrade: nothing to return' '' "$(rm -f "$TMP/plan"; do_downgrade net-check > /dev/null; cat "$TMP/plan" 2>/dev/null || true)"
printf 'downgrade webui\tnot_started\tx\ncurl\tnot_started\tx\n' > "$TMP/results"
assert_eq 'results: a finished group keeps the return of a package' "downgrade webui" "$(other_results entware done | cut -f1)"
assert_eq 'results: a full return replaces it' "curl" "$(other_results downgrade done | cut -f1)"
rm -f "$TMP/results"
cp "$TMP/conf.before" "$OPKG_CONF"
assert_eq 'downgrade: refused in dev' 'refused' "$(do_downgrade > /dev/null || echo refused)"
write_ahead
assert_eq 'ahead: nothing in dev' '' "$(cat "$TMP/ahead")"

rm "$OPKG_LISTS/aggr6"
assert_eq 'ahead: unread list is not a missing package' '' "$(ahead | grep aggregate6 || true)"
{ db_pkg geo-split 2 'geo-split-data (>= 2)'; db_pkg geo-split-data 2 'webui (>= 2)'; db_pkg webui 2 ''; db_pkg sys-tune 2 '' hold,user; db_pkg net-check 2 ''; } > "$OPKG_DB"
{ feed_pkg geo-split-data 1 ''; feed_pkg webui 1 ''; feed_pkg sys-tune 1 ''; feed_pkg net-check 1 'curl'; } | gzip > "$OPKG_LISTS/kee"
assert_eq 'ahead: chain, pinned, missing dependency' 'geo-split 2 - keep
geo-split-data 2 1 keep
net-check 2 1 keep
webui 2 1 keep
sys-tune 2 1 keep' "$(ahead)"

# What health checks look at
BASE="$TMP/base"
mkdir -p "$TMP/init.d"
for p in entware-care net-check webui; do
  mkdir -p "$BASE/$p/scripts"; echo "echo '$p status: Fail'; exit 1" > "$BASE/$p/scripts/status.sh"
done
printf 'ENABLED=yes\nPROCS="no-such-1 no-such-2"\n' > "$TMP/init.d/S50x"; chmod +x "$TMP/init.d/S50x"
# shellcheck disable=SC2329  # used by probe
nslookup() { :; }
probed() { probe | awk '{ printf "%s ", $2 }'; }
assert_eq 'health: net-check is skipped by default' 'webui no-such-1 no-such-2 DNS ' "$(probed)"
HEALTH_SKIP="net-check webui no-such-2"
assert_eq 'health: several names are skipped' 'no-such-1 DNS ' "$(probed)"
# shellcheck disable=SC2034  # used by probe
HEALTH_SKIP=""
assert_eq 'health: nothing is skipped' 'net-check webui no-such-1 no-such-2 DNS ' "$(probed)"
unset -f nslookup

printf 'one\ntwo\nthree\nmine\n' > "$TMP/c"
printf 'zero\none\nTWO\nthree\n' > "$TMP/c-opkg"
assert_eq 'merge: insert only' 'zero one two three mine' "$(config_merged "$TMP/c" 1 | tr '\n' ' ' | sed 's/ $//')"
assert_eq 'merge: replace only' 'one TWO three mine' "$(config_merged "$TMP/c" 2 | tr '\n' ' ' | sed 's/ $//')"
assert_eq 'merge: everything = new file' "$(cat "$TMP/c-opkg")" "$(config_merged "$TMP/c" 1,2,3)"
assert_eq 'merge: nothing = my file' "$(cat "$TMP/c")" "$(config_merged "$TMP/c" 9)"

# Only the default of the installed version is new
sum=$(sha256sum "$TMP/c-opkg" | cut -d' ' -f1); other=$(printf '%064d' 0)
fresh() { if config_is_new "$TMP/c"; then echo new; else echo old; fi; }
db() { printf 'Package: a\nStatus: install user %s\nConffiles:\n %s %s\nInstalled-Time: 1\n' "$1" "$TMP/c" "$2"; }
OPKG_DB="$TMP/db"
db installed "$sum" > "$OPKG_DB"; assert_eq 'configs: default of the installed version' new "$(fresh)"
db installed "$other" > "$OPKG_DB"; assert_eq 'configs: left by another version' old "$(fresh)"
{ db installed "$other"; echo; db not-installed "$sum"; } > "$OPKG_DB"
assert_eq 'configs: a version that is not installed does not count' old "$(fresh)"
: > "$OPKG_DB"; assert_eq 'configs: no record, show it' new "$(fresh)"

# shellcheck disable=SC2034  # used by trim_log
LOG_KEEP_LINES=10 LOG_FILE="$TMP/trim.log"
seq 11 > "$LOG_FILE"; trim_log
assert_eq 'log: up to 10% over the limit stays' '11' "$(wc -l < "$LOG_FILE" | tr -d ' ')"
seq 12 > "$LOG_FILE"; trim_log
assert_eq 'log: the last lines are kept' '3 12 10' "$(head -n 1 "$LOG_FILE") $(tail -n 1 "$LOG_FILE") $(wc -l < "$LOG_FILE" | tr -d ' ')"

test_summary 'entware-care'
