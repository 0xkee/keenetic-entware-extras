#!/opt/bin/sh
# Show entware-care status: updates, last result, health.
# Reads files only (no opkg calls): the WebUI polls it.
# Usage: status.sh [--json] [--color|--no-color]
# shellcheck disable=SC3043
# shellcheck disable=SC1091
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/../../lib/common.sh"
. "$SCRIPT_DIR/../../lib/status.sh"
. "$SCRIPT_DIR/../config/defaults.conf"
# shellcheck source=/dev/null
if [ -f "$SCRIPT_DIR/../config/config.conf" ]; then . "$SCRIPT_DIR/../config/config.conf"; fi
status_setup_colors "$(_status_parse_color_arg "$@")"

STATE="/opt/var/lib/entware-care"
TAB="$(printf '\t')"
_json_details="" _json_checks="" _json_extras=""
_now="$(date +%s)"

ago() {
  local age=$((_now - $1))
  if [ "$age" -lt 60 ]; then echo "just now"
  elif [ "$age" -lt 3600 ]; then echo "$((age / 60)) min ago"
  elif [ "$age" -lt 172800 ]; then echo "$((age / 3600)) h ago"
  else echo "$((age / 86400)) days ago"; fi
}

# Router local time: Entware programs run in UTC
_tz="$(cat /etc/TZ 2>/dev/null || true)"
local_date() { if [ -n "$_tz" ]; then TZ="$_tz" date "$@"; else date "$@"; fi; }

# The first UPDATE_HOUR:minute on a day of the automatic run, see is_run_day
# Args: $1 - minute
next_run() {
  local from="$_now" last due wait
  last="$(cat "$STATE/last_auto" 2>/dev/null || true)"
  if [ -n "$last" ] && [ "$last" -le "$_now" ]; then
    due=$((last + CHECK_EVERY_DAYS * 86400 - 43200))
    if [ "$due" -gt "$from" ]; then from="$due"; fi
  fi
  wait="$(local_date -d "@$from" '+%H %M' | awk -v h="$UPDATE_HOUR" -v m="$1" '
    { w = h * 60 + m - $1 * 60 - $2; print (w < 0 ? w + 1440 : w) }')"
  local_date -d "@$((from + wait * 60))" '+%-d %b at %H:%M'
}

# --- Collect ---
_enabled=0
if [ "$(cat "$STATE/mode" 2>/dev/null)" = "off" ]; then _enabled=1; fi
# Packages changed by hand since the last check: drop what is not old any more
_opkg_db="/opt/lib/opkg/status"
for _f in upgradable ahead; do
  if [ ! -s "$STATE/$_f" ] || [ -e "$STATE/lock" ] || ! [ "$_opkg_db" -nt "$STATE/$_f" ]; then continue; fi
  if awk -F '\t' '
    NR == FNR {
      if ($0 ~ /^Package: /) p = substr($0, 10)
      if ($0 ~ /^Version: /) ver[p] = substr($0, 10)
      if ($0 ~ /^Status: .*not-installed/) delete ver[p]
      next
    }
    ver[$2] == $3' "$_opkg_db" "$STATE/$_f" > "$STATE/$_f.$$"; then
    mv "$STATE/$_f.$$" "$STATE/$_f"
  else rm -f "$STATE/$_f.$$"; fi
done
# Channel of our packages; empty: the repository is not ours
_channel="$(sed -nE 's#^src/gz kee https://0xkee\.github\.io/keenetic-entware-extras/(stable|dev)/?[[:space:]]*$#\1#p' /opt/etc/opkg.conf 2>/dev/null | head -n 1)"
# Installed versions that are newer than in stable
_ahead=""
if [ "$_channel" = "stable" ]; then _ahead="$(cat "$STATE/ahead" 2>/dev/null || true)"; fi
_updates=0
if [ -f "$STATE/upgradable" ]; then _updates="$(wc -l < "$STATE/upgradable" | tr -d ' ')"; fi

_last_check="Never"
if [ -s "$STATE/last_check" ]; then _last_check="$(ago "$(cat "$STATE/last_check")")"; fi
_last_update="None yet"
if [ -s "$STATE/last_update" ]; then
  IFS="$TAB" read -r _t _n < "$STATE/last_update"
  _last_update="$(ago "$_t"), $_n package"
  if [ "$_n" -ne 1 ]; then _last_update="${_last_update}s"; fi
fi
# Next automatic run, like "2 Jan at 04:26". Empty: it is off or no cron job
_next="" _auto_text="Off, no automatic check"
if [ "$_enabled" -eq 0 ]; then
  case "$CHECK_EVERY_DAYS" in
    1) _auto_text="Daily" ;; 7) _auto_text="Weekly" ;; 30) _auto_text="Monthly" ;;
    *) _auto_text="Every $CHECK_EVERY_DAYS days" ;;
  esac
  if [ -z "$AUTO_GROUPS" ]; then _auto_text="Check only"; fi
  _minute="$(awk '/entware-care\.sh auto/ { print $1; exit }' /opt/etc/crontab 2>/dev/null || true)"
  if [ -n "$_minute" ]; then
    _next="$(next_run "$_minute")"
    _auto_text="$_auto_text, next: $_next"
  fi
fi

# Job: the file outlives a killed process, so check the process too
_job="idle" _step="" _target="" _msg="" _alive=""
_pid="$(cat "$STATE/lock/pid" 2>/dev/null || true)"
if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then _alive=1; fi
if [ -s "$STATE/job" ] && { [ -n "$_alive" ] || [ $((_now - $(file_mtime "$STATE/job"))) -lt 30 ]; }; then
  _job="running"
  IFS="$TAB" read -r _step _target _msg < "$STATE/job" || true
fi

# Updates that wait for their turn
_queue=""
if [ -n "$_alive" ] || { [ -d "$STATE/queue" ] && [ $((_now - $(file_mtime "$STATE/queue"))) -lt 30 ]; }; then
  _queue="$(ls -1tr "$STATE/queue" 2>/dev/null || true)"
fi

# Results: target, state, message. An unfinished rollback comes first
_results="$(cat "$STATE/results" 2>/dev/null || true)"
_pending=""
if [ "$_job" != "running" ] && [ -f "$STATE/txn/armed" ]; then
  _pending="$(cat "$STATE/txn/target" 2>/dev/null || echo "-")"
  # No result of its own: killed. Otherwise the rollback was tried and failed
  if ! printf '%s\n' "$_results" | grep -q "^$_pending$TAB"; then
    _results="$_pending${TAB}failed${TAB}The update was interrupted. Previous versions will be restored automatically in a few minutes.
$_results"
  fi
fi
_result=""
for _s in failed rolled_back not_started; do
  if [ -z "$_result" ] && printf '%s\n' "$_results" | grep -q "$TAB$_s$TAB"; then _result="$_s"; fi
done

# Health: saved by the last check + free space now
# Little = less than 10%, but never more than 20 MB: big USB drives have enough
read -r _total _free <<DF
$(df -kP /opt | awk 'END { print $(NF-4), $(NF-2) }')
DF
_min=$((_total / 10))
if [ "$_min" -gt 20480 ]; then _min=20480; fi
_free_h="$(format_size_kb "$_free") ($((_free * 100 / _total))%)"
if [ "$_free" -lt "$_min" ]; then
  _health="warn${TAB}Only $_free_h free on /opt${TAB}Updates may not fit"
else
  _health="ok${TAB}$_free_h free on /opt${TAB}"
fi
if [ -s "$STATE/check_error" ]; then
  _health="$_health
warn${TAB}$(cat "$STATE/check_error")${TAB}Check the router internet connection"
fi
if [ "$_enabled" -eq 0 ] && { ! pidof cron >/dev/null 2>&1 || ! grep -q 'entware-care\.sh auto' /opt/etc/crontab 2>/dev/null; }; then
  _health="$_health
warn${TAB}The automatic check does not run${TAB}Run: /opt/etc/init.d/S10cron start; entware-care schedule"
fi
if [ -s "$STATE/health" ]; then
  _health="$_health
$(cat "$STATE/health")"
fi
_worst="$(printf '%s\n' "$_health" | awk -F '\t' '$1 == "fail" { f = 1 } $1 == "warn" { w = 1 } END { print f ? "fail" : (w ? "warn" : "ok") }')"

# --- Badge ---
_plural="s"
if [ "$_updates" -eq 1 ]; then _plural=""; fi
if [ "$_job" = "running" ]; then
  _badge="busy"
  case "$_step" in check) _text="Checking" ;; rollback) _text="Restoring" ;; *) _text="Updating" ;; esac
elif [ "$_result" = "failed" ]; then _badge="error" _text="Update failed"
elif [ "$_worst" = "fail" ]; then _badge="error" _text="Needs attention"
elif [ "$_result" = "rolled_back" ]; then _badge="caution" _text="Rolled back"
elif [ "$_result" = "not_started" ]; then _badge="caution" _text="Not updated"
elif [ "$_updates" -gt 0 ]; then _badge="caution" _text="$_updates update$_plural"
elif [ "$_worst" = "warn" ]; then _badge="caution" _text="Needs attention"
elif [ "$_last_check" = "Never" ]; then _badge="stopped" _text="Not checked yet"
else _badge="ok" _text="Up to date"; fi

STATUS_OK=0
if [ "$_badge" = "error" ]; then STATUS_OK=1; fi
status_check_version "entware-care"

# --- JSON ---
if [ "${1:-}" = "--json" ]; then
  _esc='function esc(s) { gsub(/[\\"]/, "\\\\&", s); return s }'
  status_detail "last_check" "$_last_check"
  status_detail "last_update" "$_last_update"
  status_detail "automatic_updates" "$_auto_text"
  status_detail "version" "${_st_version:-unknown}"
  status_extra "badge" "{$(json_kv state "$_badge"),$(json_kv text "$_text")}"
  status_extra "channel" "\"$_channel\""
  status_extra "ahead" "[$(printf '%s\n' "$_ahead" | awk -F '\t' "$_esc"'
    NF > 4 {
      printf "%s{\"name\":\"%s\",\"installed\":\"%s\",\"stable\":\"%s\",\"action\":\"%s\",\"needed_by\":\"%s\"}", sep, esc($2), esc($3), ($4 == "-" ? "" : esc($4)), $5, ($6 == "-" ? "" : esc($6))
      sep = ","
    }')]"
  status_extra "auto_next" "\"$_next\""
  status_extra "job" "{$(json_kv state "$_job"),$(json_kv step "$_step"),$(json_kv target "${_target#-}"),$(json_kv message "$_msg")}"
  status_extra "queue" "[$(printf '%s\n' "$_queue" | awk 'NF { printf "%s\"%s\"", sep, $0; sep = "," }')]"
  status_extra "results" "[$(printf '%s\n' "$_results" | awk -F '\t' -v pending="$_pending" "$_esc"'
    NF > 1 {
      printf "%s{\"target\":\"%s\",\"state\":\"%s\",\"message\":\"%s\",\"closable\":%s}", sep, ($1 == "-" ? "" : $1), $2, esc($3), (pending != "" && $1 == pending ? "false" : "true")
      sep = ","
    }')]"
  _groups=""
  for _g in kee entware core; do
    _pkgs="$(awk -F '\t' -v g="$_g" -v held="$STATE/held" "$_esc"'
      BEGIN { while ((getline line < held) > 0) bad[line] = 1 }
      $1 == g {
        printf "%s{\"name\":\"%s\",\"from\":\"%s\",\"to\":\"%s\"", sep, esc($2), esc($3), esc($4)
        if (($2 " " $4) in bad) printf ",\"note\":\"This version failed before, automatic updates skip it\""
        printf "}"; sep = ","
      }' "$STATE/upgradable" 2>/dev/null || true)"
    _warn="" _auto="false"
    case " $AUTO_GROUPS " in *" $_g "*) if [ "$_enabled" -eq 0 ]; then _auto="true"; fi ;; esac
    case "$_g" in
      kee) _title="Keenetic Extras packages" ;;
      entware) _title="Entware packages" ;;
      core)
        _title="Entware core"
        _warn="Everything on Entware depends on these packages. If they break, automatic rollback may not work and Entware may have to be reinstalled. Do not restart the router during this update." ;;
    esac
    json_arr_add _groups "{$(json_kv id "$_g"),$(json_kv title "$_title"),$(json_kv warning "$_warn"),\"auto\":$_auto,\"packages\":[$_pkgs]}"
  done
  status_extra "groups" "[$_groups]"
  status_extra "health" "[$(printf '%s\n' "$_health" | awk -F '\t' "$_esc"'
    { printf "%s{\"state\":\"%s\",\"text\":\"%s\",\"hint\":\"%s\"}", sep, $1, esc($2), esc($3); sep = "," }')]"
  status_extra "configs" "[$(awk -F '\t' '{ printf "%s{\"file\":\"%s\",\"added\":%d,\"removed\":%d}", sep, $1, $2, $3; sep = "," }' "$STATE/configs" 2>/dev/null || true)]"
  status_check_result "health" "$_worst"
  # running: nothing to keep running here, the badge tells the state
  status_emit_json "$_enabled" 0 "$STATUS_OK"
  exit 0
fi

# --- Text: first line and "Version:" are parsed by kee-status.sh ---
_word="✓ Alive"
if [ "$STATUS_OK" -ne 0 ]; then _word="✗ Fail"; fi
_text_buf="entware-care status: ${_word}
"
status_section "Updates"
_mark="ok"
case "$_badge" in caution) _mark="warn" ;; error) _mark="fail" ;; busy|stopped) _mark="" ;; esac
status_line "State" "$_text" "$_mark"
if [ -n "$_results" ]; then
  while IFS="$TAB" read -r _t _s _m; do
    if [ -n "$_m" ]; then status_line "Last result" "$_m"; fi
  done <<RESULTS
$_results
RESULTS
fi
status_line "Last check" "$_last_check"
status_line "Last update" "$_last_update"
status_line "Automatic" "$_auto_text"
status_line "Channel" "${_channel:-not standard, see /opt/etc/opkg.conf}"
if [ "$_updates" -gt 0 ]; then
  status_blank
  status_section "Available"
  while IFS="$TAB" read -r _g _p _from _to; do
    status_line "$_g" "$_p $_from → $_to"
  done < "$STATE/upgradable"
fi
if [ -n "$_ahead" ]; then
  status_blank
  status_section "Newer than stable"
  while IFS="$TAB" read -r _g _p _from _to _act _users; do
    if [ "$_to" = "-" ]; then _to="not in stable"; else _to="stable: $_to"; fi
    if [ "$_act" = "back" ]; then _to="$_to, can return"
    elif [ -n "${_users#-}" ]; then _to="$_to, needed by $_users"; fi
    status_line "$_g" "$_p $_from ($_to)"
  done <<AHEAD
$_ahead
AHEAD
  if printf '%s\n' "$_ahead" | grep -q "${TAB}back$"; then status_line_cont "To return: entware-care downgrade [PACKAGE...]"; fi
fi
status_blank
status_section "Health"
while IFS="$TAB" read -r _s _t _h; do
  status_line_cont "$_t" "$_s"
  if [ -n "$_h" ]; then status_line_cont "  $_h"; fi
done <<LIST
$_health
LIST
if [ -s "$STATE/configs" ]; then
  status_line "Settings" "$(wc -l < "$STATE/configs" | tr -d ' ') new default file(s) to review: entware-care configs"
fi
status_show_version
status_emit_text
exit "$STATUS_OK"
