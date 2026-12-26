#!/opt/bin/sh
# Common shared functions for keenetic-entware-extras scripts.
# Usage: source this file from other scripts:
#   SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
#   . "$SCRIPT_DIR/../lib/common.sh"
# shellcheck disable=SC3043  # 'local' supported by ash/busybox sh

# Log message with script name tag
# Args: $1 - message
log() {
  local tag
  tag="${0##*/}"
  tag="${tag%.sh}"
  logger -t "$tag" "$1"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$tag] $1"
}

# Log error to stderr and syslog
# Args: $1 - error message
log_error() {
  local tag
  tag="${0##*/}"
  tag="${tag%.sh}"
  logger -t "$tag" -p user.err "$1"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$tag] ERROR: $1" >&2
}

# Check if command exists
# Args: $1 - command name
require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log_error "Required command not found: $1"
    exit 1
  fi
}

# Check if running on Entware (router)
is_entware() {
  [ -d /opt/etc ]
}

# Check if a service is enabled (symlink exists in /opt/etc/init.d/).
# Args: $1 - init script name (e.g. "S99geo-split")
# Returns: 0 if enabled, 1 if disabled
is_service_enabled() {
  [ -L "/opt/etc/init.d/$1" ]
}

# Detect router LAN IP address (Keenetic br0 bridge).
# Method: br0 is the standard LAN bridge on Keenetic routers.
# Fallback: ip route get → source IP (may return tunnel/WAN IP on tunneled setups).
# stdout: IP address or empty string
detect_router_ip() {
  local ip=""
  ip=$(ip -4 addr show br0 2>/dev/null | awk '/inet / {split($2, a, "/"); print a[1]; exit}')
  if [ -z "$ip" ]; then
    ip=$(ip route get 1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
  fi
  printf '%s' "$ip"
}

# Detect router LAN IPv6 address (Keenetic br0 bridge, global scope).
# Returns the first global-scope IPv6 address on br0.
# stdout: IPv6 address or empty string
detect_router_ip6() {
  ip -6 addr show br0 2>/dev/null \
    | awk '/inet6.*global/ {split($2, a, "/"); print a[1]; exit}'
}

# Get file modification time as epoch seconds (BusyBox compatible).
# BusyBox stat does not support GNU -c format.
# Args: $1 - file path
file_mtime() {
  stat -t "$1" | awk '{print $13}'
}

# Check if file is fresh (younger than max_age seconds).
# Uses file_mtime() to get modification time.
# Args: $1 - file path, $2 - max age in seconds
# Returns: 0 if file exists and is younger than max_age, 1 otherwise
is_cache_fresh() {
  local file="$1" max_age="$2"
  [ -s "$file" ] || return 1  # -s: exists AND non-empty (0-byte cache = stale)
  local file_age
  file_age=$(( $(date +%s) - $(file_mtime "$file") ))
  [ "$file_age" -lt "$max_age" ]
}

# Format seconds as human-readable age.
# Examples: "2d 5h 30m", "1h 15m 3s", "8m 42s", "5s"
# Args: $1 - age in seconds (non-negative integer)
# stdout: formatted string
format_age() {
  local seconds="$1"
  local days hours mins secs result=""
  days=$((seconds / 86400))
  hours=$(( (seconds % 86400) / 3600 ))
  mins=$(( (seconds % 3600) / 60 ))
  secs=$((seconds % 60))
  [ "$days" -gt 0 ] && result="${days}d ${hours}h ${mins}m"
  [ -z "$result" ] && [ "$hours" -gt 0 ] && result="${hours}h ${mins}m ${secs}s"
  [ -z "$result" ] && [ "$mins" -gt 0 ] && result="${mins}m ${secs}s"
  [ -z "$result" ] && result="${secs}s"
  printf '%s\n' "$result"
}

# Format kilobytes as human-readable size with adaptive unit (KB/MB/GB).
# Uses best-fit unit: <1024 → "X KB", <1M → "X.X MB", else → "X.X GB".
# Args: $1 - size in kilobytes
# stdout: formatted string, e.g. "432 KB", "11.1 MB", "1.2 GB"
format_size_kb() {
  local kb="$1"
  awk "BEGIN{
    if ($kb < 1024) printf \"%d KB\", $kb
    else if ($kb < 1048576) printf \"%.1f MB\", $kb/1024
    else printf \"%.1f GB\", $kb/1048576
  }"
}

# Non-daemon runtime PID marker.
# Writes: line 1 = PID, line 2 = system uptime seconds (boot-relative).
# Line 2 enables clock-skew-immune uptime calculation in status_check_uptime().
# Args: $1 - pidfile path
update_pid_file() {
  rm -f "$1"
  printf '%s\n%s\n' "$$" "$(awk '{printf "%d", $1}' /proc/uptime)" > "$1"
}

# Read installed package version from the opkg database.
# Does not call opkg: it allows one copy at a time, so a status page would get
# no version during an update, and could even make that update fail.
# Args: $1 - package name
# Env: _OPKG_STATUS - override database path (tests)
# stdout: version string, or empty if not installed
installed_pkg_version() {
  awk -v name="$1" '
    /^Package:/ { found = ($2 == name); version = "" }
    found && /^Version:/ { version = $2 }
    found && /^Status:.* installed$/ { ok = 1 }
    /^$/ { if (found && ok) exit; found = 0; ok = 0 }
    END { if (found && ok) print version }' "${_OPKG_STATUS:-/opt/lib/opkg/status}" 2>/dev/null || true
}

# Total physical RAM in MB (MemTotal from /proc/meminfo).
# Used for low-RAM tuning (e.g. 128 MB router: 121).
# Env: _MEMINFO - override meminfo path (tests)
# stdout: integer MB, or 0 if unavailable
mem_total_mb() {
  awk '/^MemTotal:/ { printf "%d", $2 / 1024; found = 1 } END { if (!found) printf "0" }' \
    "${_MEMINFO:-/proc/meminfo}" 2>/dev/null || echo 0
}

# Firmware version title (e.g. "5.2"), cached per boot.
# ndmc spawns a ~3 MB process and loads ndm; firmware changes only with
# reboot, so cache is keyed by kernel boot_id (no TTL needed).
# Cache format: "<boot_id> <title>". Empty result is not cached.
# Env: _FW_CACHE, _BOOT_ID_FILE - override paths (tests)
# stdout: version title, or empty if ndmc unavailable
fw_version() {
  local cache="${_FW_CACHE:-/tmp/kee-fw-version}"
  local boot_id="" title=""
  boot_id=$(cat "${_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" 2>/dev/null) || boot_id=""
  if [ -n "$boot_id" ] && [ -f "$cache" ]; then
    title=$(awk -v b="$boot_id" '$1 == b { print $2; exit }' "$cache" 2>/dev/null) || title=""
    if [ -n "$title" ]; then
      printf '%s\n' "$title"
      return 0
    fi
  fi
  command -v ndmc >/dev/null 2>&1 || return 0
  title=$(ndmc -c "show version" 2>/dev/null | awk '/title:/ { print $2; exit }') || title=""
  [ -n "$title" ] || return 0
  [ -n "$boot_id" ] && printf '%s %s\n' "$boot_id" "$title" > "$cache" 2>/dev/null || true
  printf '%s\n' "$title"
}

# Escape a string for safe JSON value embedding (no surrounding quotes).
# Handles: backslash, double-quote, newline, tab.
# POSIX-compatible via awk.
# Args: $1 - string to escape
# stdout: escaped string
json_escape_val() {
  printf '%s' "$1" | awk '
    BEGIN { ORS="" }
    {
      gsub(/[\\"]/, "\\\\&")  # "\\\"" as a replacement loses the backslash in BusyBox awk
      n = split($0, part, "\t"); line = part[1]
      for (i = 2; i <= n; i++) line = line "\\t" part[i]
      if (NR > 1) printf "\\n"
      printf "%s", line
    }
  '
}

# Emit a JSON key-value pair: "key":"value" (value is escaped).
# Args: $1 - key, $2 - value
# stdout: "key":"escaped_value"
json_kv() {
  printf '"%s":"%s"' "$1" "$(json_escape_val "$2")"
}

# Escape a string for JSON into variable _je (no fork for clean values).
# Fast path: value without backslash, quote, tab or newline → copied as is
# (the common case for status details). Otherwise falls back to
# json_escape_val (awk). Same escaping semantics as json_escape_val.
# Args: $1 - string to escape
# Sets: _je
json_escape_var() {
  case "$1" in
    *\\*|*\"*|*'	'*|*'
'*) _je="$(json_escape_val "$1")" ;;
    *) _je="$1" ;;
  esac
}

# Emit a JSON key with numeric value: "key":number
# Args: $1 - key, $2 - numeric value
# stdout: "key":number
json_kv_num() {
  printf '"%s":%s' "$1" "${2:-0}"
}

# Emit a JSON key with boolean value: "key":true/false
# Args: $1 - key, $2 - 0 for true, non-0 for false
# stdout: "key":true or "key":false
json_kv_bool() {
  if [ "${2:-1}" = "0" ]; then
    printf '"%s":true' "$1"
  else
    printf '"%s":false' "$1"
  fi
}

# Emit a JSON key with check status: "key":"status"
# Args: $1 - key, $2 - status: "ok"|"warn"|"fail"
# stdout: "key":"status"
json_check() {
  printf '"%s":"%s"' "$1" "$2"
}

# Append element to JSON array string variable (comma-separated).
# Uses eval to update the caller's variable by name.
# Args: $1 - variable name, $2 - JSON element string
json_arr_add() {
  eval "_ja_v=\"\${$1}\""
  if [ -z "$_ja_v" ]; then
    eval "$1=\"\$2\""
  else
    eval "$1=\"\${_ja_v},\$2\""
  fi
}

# Get monotonic milliseconds (BusyBox date has no %N).
# Uses /proc/uptime centiseconds if available, else seconds*1000.
# stdout: integer milliseconds
get_ms() {
  if [ -f /proc/uptime ]; then
    awk '{printf "%d", $1 * 1000}' /proc/uptime
  else
    printf '%d000' "$(date +%s)"
  fi
}
