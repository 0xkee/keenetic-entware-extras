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
