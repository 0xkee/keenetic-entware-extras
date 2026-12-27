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
. "$SCRIPT_DIR/zram-size.sh"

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
  _z_algo="$(zram_algo_now)"
  # mm_stat: orig_data_size compr_data_size mem_used_total ... (bytes)
  # ratio from bytes (MB rounding hides it while little is swapped)
  eval "$(awk '{printf "_z_orig=%d _z_compr=%d _z_used=%d _z_ratio=%s\n", $1/1048576, $2/1048576, $3/1048576, ($2 > 0 ? sprintf("%.1f", $1/$2) : "-")}' "$ZSYS/mm_stat")"
fi

_enabled=1
is_service_enabled "S01sys-tune" && _enabled=0

_z_want="$(zram_size_mb)"

status_check_version "sys-tune"

# enabled = tweaks are on (autostart link).
# running = tweaks are applied: zram is on, or this router does not need it.
_running="$_z_active"
[ "$_enabled" -eq 0 ] && [ "$_z_want" -eq 0 ] && _running=0
_z_word="Off"
_z_next=""  # settings that could not be applied at once (see zram_start)
_z_pending=1  # turned off, but swap stays on until reboot (see zram_stop)
if [ "$_z_active" -eq 0 ]; then
  _z_word="On"
  if [ "$_enabled" -ne 0 ] || [ "$_z_want" -eq 0 ]; then
    _z_pending=0
    _z_word="Off after reboot"
  elif [ -n "$(zram_pending)" ]; then
    _z_next="$(zram_pending) after reboot"
    _z_word="On, $_z_next"
  fi
fi

# --- Checks ---
STATUS_OK=0
_z_mark="" _mem_mark="ok"
if [ "$_enabled" -eq 0 ]; then
  if [ "$_z_pending" -eq 0 ]; then _z_mark="warn"
  elif [ "$_running" -eq 0 ]; then _z_mark="ok"
  else _z_mark="fail"; STATUS_OK=1; fi
  status_check_result "zram" "$_z_mark"
fi
[ "$_mem_avail" -lt 10 ] && _mem_mark="warn"
status_check_result "mem_available" "$_mem_mark"

# --- Output ---
if [ "${1:-}" = "--json" ]; then
  status_detail "zram" "$_z_word"
  status_detail "zram_config" "${ZRAM_SIZE:-auto} (${_z_want} MB)"
  if [ "$_z_active" -eq 0 ]; then
    status_detail "zram_size_mb" "$_z_size" "num"
    status_detail "zram_algo" "$_z_algo"
    # Strings: the WebUI paints a numeric 0 red, and here 0 is normal
    status_detail "zram_data_mb" "$_z_orig"
    status_detail "zram_compressed_mb" "$_z_compr"
    status_detail "zram_ram_used_mb" "$_z_used"
    status_detail "zram_ratio" "$_z_ratio"
  fi
  status_detail "mem_total_mb" "$_mem_total" "num"
  status_detail "mem_available_mb" "$_mem_avail" "num"
  status_detail "version" "${_st_version:-unknown}"
  status_emit_json "$_enabled" "$_running" "$STATUS_OK"
  exit 0
fi

# Text: first line "<pkg> status: <word>" + "Version:" line are parsed by kee-status.sh
_status_word="✓ Alive"
if [ "$_enabled" -ne 0 ]; then _status_word="⚠ Disabled"
elif [ "$STATUS_OK" -ne 0 ]; then _status_word="✗ Fail"; fi
_text_buf="sys-tune status: ${_status_word}
"
status_section "zram"
if [ "$_z_active" -eq 0 ]; then
  status_line "Swap" "active, ${_z_size} MB, ${_z_algo}" "ok"
  if [ "$_z_pending" -eq 0 ]; then status_line "Turned off" "after reboot"; fi
  if [ -n "$_z_next" ]; then status_line "Pending" "$_z_next"; fi
  status_line "Swapped" "${_z_orig} MB → ${_z_compr} MB (x${_z_ratio}), RAM used ${_z_used} MB"
else
  status_line "Swap" "off" "$_z_mark"
fi
status_line "Config" "ZRAM_SIZE=${ZRAM_SIZE:-auto} → ${_z_want} MB"
status_blank
status_section "System"
status_line "Memory" "${_mem_avail} / ${_mem_total} MB available" "$_mem_mark"
if [ "$_enabled" -eq 0 ]; then status_line "Autostart" "enabled (S01sys-tune)"; else status_line "Autostart" "disabled"; fi
status_show_version
status_emit_text
exit "$STATUS_OK"
