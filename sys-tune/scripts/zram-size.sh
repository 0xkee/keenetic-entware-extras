#!/opt/bin/sh
# Sourced by S01sys-tune and status.sh, after lib/common.sh and the config.
# shellcheck disable=SC3043

# Wanted zram size in MB (0 = off). Empty ZRAM_SIZE: RAM/4 below 256 MB of RAM.
zram_size_mb() {
  local _mb
  case "${ZRAM_SIZE:-}" in
    '')
      _mb="$(mem_total_mb)"
      if [ "$_mb" -gt 0 ] && [ "$_mb" -lt 256 ]; then echo $((_mb / 4)); else echo 0; fi ;;
    *[!0-9]*) echo 0 ;;
    *) echo "$ZRAM_SIZE" ;;
  esac
}

# Algorithm the device uses now
zram_algo_now() {
  sed 's/.*\[\(.*\)\].*/\1/' "$ZSYS/comp_algorithm"
}

# Wanted settings that differ from the active device: "128 MB", "zstd",
# "128 MB, zstd" or nothing. An algorithm unknown to the kernel does not count.
zram_pending() {
  local _p="" _algo="${ZRAM_ALGO:-lzo}"
  [ "$(cat "$ZSYS/disksize")" = "$(($(zram_size_mb) * 1048576))" ] || _p="$(zram_size_mb) MB"
  if [ "$(zram_algo_now)" != "$_algo" ] && grep -qw "$_algo" "$ZSYS/comp_algorithm"; then
    _p="${_p:+$_p, }$_algo"
  fi
  echo "$_p"
}
