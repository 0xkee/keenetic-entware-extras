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
# shellcheck disable=SC2034  # used by is_install_day
AUTO_EVERY_DAYS=7
install_day() { is_install_day && echo yes || echo no; }
rm -f "$TMP/last_auto"
assert_eq 'install day: never installed' 'yes' "$(install_day)"
echo $(($(date +%s) - 6 * 86400)) > "$TMP/last_auto"
assert_eq 'install day: 6 of 7 days' 'no' "$(install_day)"
echo $(($(date +%s) - 7 * 86400 + 60)) > "$TMP/last_auto"
assert_eq 'install day: a minute less than 7 days' 'yes' "$(install_day)"
echo $(($(date +%s) + 86400)) > "$TMP/last_auto"
assert_eq 'install day: date in the future' 'yes' "$(install_day)"

# The scheduled run: which nights install, when the date is saved
# shellcheck disable=SC2329  # used by do_auto
{
do_check() { :; }
do_update() { echo "$1" >> "$TMP/ran"; [ "$1" != "$BAD" ]; }
}
auto_run() { : > "$TMP/ran"; do_auto > /dev/null; tr '\n' ' ' < "$TMP/ran"; }
# shellcheck disable=SC2034
AUTO_GROUPS="kee entware" TXN="$TMP/txn"
: > "$TMP/auto"; rm -f "$TMP/last_auto"
BAD=kee
assert_eq 'auto: failure does not stop the other group' 'kee entware ' "$(auto_run)"
assert_eq 'auto: failure, the date is not saved' 'no' "$([ -f "$TMP/last_auto" ] && echo yes || echo no)"
BAD=""
assert_eq 'auto: tried again' 'kee entware ' "$(auto_run)"
assert_eq 'auto: next night is skipped' '' "$(auto_run)"

printf 'one\ntwo\nthree\nmine\n' > "$TMP/c"
printf 'zero\none\nTWO\nthree\n' > "$TMP/c-opkg"
assert_eq 'merge: insert only' 'zero one two three mine' "$(config_merged "$TMP/c" 1 | tr '\n' ' ' | sed 's/ $//')"
assert_eq 'merge: replace only' 'one TWO three mine' "$(config_merged "$TMP/c" 2 | tr '\n' ' ' | sed 's/ $//')"
assert_eq 'merge: everything = new file' "$(cat "$TMP/c-opkg")" "$(config_merged "$TMP/c" 1,2,3)"
assert_eq 'merge: nothing = my file' "$(cat "$TMP/c")" "$(config_merged "$TMP/c" 9)"

test_summary 'entware-care'
