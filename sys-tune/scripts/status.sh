#!/opt/bin/sh
# Show sys-tune status (zram swap + memory).
# Usage: status.sh [--json] [--color|--no-color]
# shellcheck disable=SC3043
# shellcheck disable=SC1091
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/../../lib/common.sh"
. "$SCRIPT_DIR/../../lib/status.sh"
_CONFIG_DIR="$(cd "$SCRIPT_DIR/../config" && pwd)"
# shellcheck source=/dev/null
. "$_CONFIG_DIR/defaults.conf"
[ -f "$_CONFIG_DIR/config.conf" ] && . "$_CONFIG_DIR/config.conf"

status_setup_colors "$(_status_parse_color_arg "$@")"

ZSYS="/sys/block/zram0"
_json_details="" _json_checks="" _json_extras=""

# --- Collect ---
_mem_total=0 _mem_avail=0
eval "$(awk '/^MemTotal:/{printf "_mem_total=%d\n", $2/1024}
             /^MemAvailable:/{printf "_mem_avail=%d\n", $2/1024}' /proc/meminfo)"

_z_active=1 _z_size=0 _z_algo="" _z_orig=0 _z_compr=0 _z_used=0 _z_ratio="-"
if grep -q '^/dev/zram0 ' /proc/swaps 2>/dev/null; then
  _z_active=0
  _z_size=$(($(cat "$ZSYS/disksize") / 1048576))
  _z_algo="$(sed 's/.*\[\(.*\)\].*/\1/' "$ZSYS/comp_algorithm")"
  # mm_stat: orig_data_size compr_data_size mem_used_total ... (bytes)
  # ratio from bytes (MB rounding hides it while little is swapped)
  eval "$(awk '{printf "_z_orig=%d _z_compr=%d _z_used=%d _z_ratio=%s\n", $1/1048576, $2/1048576, $3/1048576, ($2 > 0 ? sprintf("%.1f", $1/$2) : "-")}' "$ZSYS/mm_stat")"
fi

_enabled=1
is_service_enabled "S01sys-tune" && _enabled=0

# Configured target size (same rule as init: empty = RAM/4 on <256 MB)
case "${ZRAM_SIZE:-}" in
  '') if [ "$_mem_total" -gt 0 ] && [ "$_mem_total" -lt 256 ]; then _z_want=$((_mem_total / 4)); else _z_want=0; fi ;;
  *[!0-9]*) _z_want=0 ;;
  *) _z_want="$ZRAM_SIZE" ;;
esac

# Version + uptime (PIDFILE = marker written by S01sys-tune on swapon)
status_check_version "sys-tune"
_st_pid="" _st_uptime_seconds=0
[ "$_z_active" -eq 0 ] && status_check_uptime "$PIDFILE"

# enabled = "zram should be on" (autostart AND size>0): WebUI shows
# enabled+!running as Failed, so ZRAM_SIZE=0 / auto on >=256 MB → Stopped.
_want_on=1
[ "$_enabled" -eq 0 ] && [ "$_z_want" -gt 0 ] && _want_on=0

# Nothing to turn on: tell why, otherwise the WebUI toggle just flips back
_z_why=""
if [ "$_z_want" -eq 0 ] && [ "$_z_active" -ne 0 ]; then
  case "${ZRAM_SIZE:-}" in
    '') _z_why="Not needed with ${_mem_total} MB RAM. To use it anyway, set the size in settings" ;;
    *)  _z_why="Turned off in settings (size ${ZRAM_SIZE})" ;;
  esac
fi

# --- Checks ---
STATUS_OK=0
_z_mark="" _mem_mark="ok"
if [ "$_want_on" -eq 0 ]; then
  if [ "$_z_active" -eq 0 ]; then _z_mark="ok"; else _z_mark="fail"; STATUS_OK=1; fi
  status_check_result "zram" "$_z_mark"
fi
[ "$_mem_avail" -lt 10 ] && _mem_mark="warn"
status_check_result "mem_available" "$_mem_mark"

# --- Output ---
if [ "${1:-}" = "--json" ]; then
  status_detail "zram_active" "$_z_active" "bool"
  if [ -n "$_z_why" ]; then
    status_detail "zram" "$_z_why"
  else
    status_detail "zram_size_mb" "$_z_size" "num"
  fi
  status_detail "zram_config" "${ZRAM_SIZE:-auto} (${_z_want} MB)"
  if [ "$_z_active" -eq 0 ]; then
    status_detail "zram_algo" "$_z_algo"
    status_detail "zram_data_mb" "$_z_orig" "num"
    status_detail "zram_compressed_mb" "$_z_compr" "num"
    status_detail "zram_ram_used_mb" "$_z_used" "num"
    status_detail "zram_ratio" "$_z_ratio"
  fi
  status_detail "mem_total_mb" "$_mem_total" "num"
  status_detail "mem_available_mb" "$_mem_avail" "num"
  [ "$_st_uptime_seconds" -gt 0 ] && status_detail "uptime" "$_st_uptime_seconds" "num"
  status_detail "version" "${_st_version:-unknown}"
  status_emit_json "$_want_on" "$_z_active" "$STATUS_OK"
  exit 0
fi

# Text: first line "<pkg> status: <word>" + "Version:" line are parsed by kee-status.sh
_status_word="✓ Alive"
if [ "$_want_on" -ne 0 ]; then _status_word="⚠ Disabled"
elif [ "$STATUS_OK" -ne 0 ]; then _status_word="✗ Fail"; fi
_text_buf="sys-tune status: ${_status_word}
"
status_section "zram"
if [ "$_z_active" -eq 0 ]; then
  status_line "Swap" "active, ${_z_size} MB, ${_z_algo}" "ok"
  status_line "Swapped" "${_z_orig} MB → ${_z_compr} MB (x${_z_ratio}), RAM used ${_z_used} MB"
  _st_running="true"
  status_show_uptime
else
  status_line "Swap" "inactive" "$_z_mark"
  if [ -n "$_z_why" ]; then status_line "Reason" "$_z_why"; fi
fi
status_line "Config" "ZRAM_SIZE=${ZRAM_SIZE:-auto} → ${_z_want} MB"
status_blank
status_section "System"
status_line "Memory" "${_mem_avail} / ${_mem_total} MB available" "$_mem_mark"
if [ "$_enabled" -eq 0 ]; then status_line "Autostart" "enabled (S01sys-tune)"; else status_line "Autostart" "disabled"; fi
status_show_version
status_emit_text
exit "$STATUS_OK"
