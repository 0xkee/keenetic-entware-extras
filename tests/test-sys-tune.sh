#!/bin/sh
# Unit tests for sys-tune/scripts/zram-size.sh (no zram, no router).
# shellcheck disable=SC1091,SC2034  # variables are used by the sourced script
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
. "$SCRIPT_DIR/testlib.sh"
. "$ROOT/sys-tune/scripts/zram-size.sh"

ZSYS=$(mktemp -d)
trap 'rm -rf "$ZSYS"' EXIT
RAM=121
mem_total_mb() { echo "$RAM"; }
echo $((32 * 1048576)) > "$ZSYS/disksize"
echo '[lzo] deflate zstd ' > "$ZSYS/comp_algorithm"

ZRAM_SIZE=''; assert_eq 'auto on 128 MB' 30 "$(zram_size_mb)"
RAM=486; assert_eq 'auto on 512 MB: off' 0 "$(zram_size_mb)"
ZRAM_SIZE=32; ZRAM_ALGO=lzo; assert_eq 'nothing is waiting' '' "$(zram_pending)"
ZRAM_SIZE=128; assert_eq 'size is waiting' '128 MB' "$(zram_pending)"
ZRAM_ALGO=zstd; assert_eq 'both are waiting' '128 MB, zstd' "$(zram_pending)"
ZRAM_SIZE=32; assert_eq 'algorithm is waiting' 'zstd' "$(zram_pending)"
ZRAM_ALGO=lz4; assert_eq 'unknown algorithm does not wait' '' "$(zram_pending)"

test_summary 'sys-tune'
