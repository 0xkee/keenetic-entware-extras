#!/bin/sh
# Unit tests for the patched UI cache in webui/scripts/patch-stock-ui.sh.
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/kee-tests.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT HUP INT TERM

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

# Project copy, fake firmware, silent logger
P="$TMP_DIR/project"
mkdir -p "$P/webui/static" "$P/webui/config" "$TMP_DIR/htdocs" "$TMP_DIR/bin"
cp -r "$ROOT/lib" "$P/"
cp -r "$ROOT/webui/scripts" "$ROOT/webui/patches" "$P/webui/"
cp "$ROOT/webui/config/defaults.conf" "$P/webui/config/"
printf '#!/bin/sh\n' > "$TMP_DIR/bin/logger"
chmod +x "$TMP_DIR/bin/logger"
PATH="$TMP_DIR/bin:$PATH"
export PATH _HTDOCS="$TMP_DIR/htdocs" _PATCH_LOCK="$TMP_DIR/lock" _FW_CACHE="$TMP_DIR/fw"
echo '<html><head></head><body></body></html>' > "$_HTDOCS/index.html"
echo 'main one' > "$_HTDOCS/main-AAA.js"
echo 'poly' > "$_HTDOCS/polyfills-AAA.js"
echo 'css' > "$_HTDOCS/styles-AAA.css"

C="$P/webui/htdocs-cache"
OUT="$TMP_DIR/out"
run() { sh "$P/webui/scripts/patch-stock-ui.sh" "$@" > "$OUT" 2>&1; }
cached() { grep -q 'using the cache' "$OUT"; }

assert_ok 'first run succeeds' run
assert_fail 'first run builds' cached
assert_ok 'bundle is compressed' test -s "$C/main-AAA.js.gz"
assert_ok 'index is patched' grep -q inject.js "$C/index.html"
assert_fail 'lock is released' test -e "$_PATCH_LOCK"
assert_fail 'build directory is gone' test -e "$C.new"

run; assert_ok 'second run uses the cache' cached
assert_eq 'index is patched once' 1 "$(grep -o 'inject\.css' "$C/index.html" | wc -l | tr -d ' ')"

echo 'DASH_POLL_INTERVAL_SEC=77' > "$P/webui/config/config.conf"
run; assert_ok 'settings change keeps the cache' cached
assert_ok 'settings reach index.html' grep -q 'pollInterval:77000' "$C/index.html"

run --force; assert_fail '--force rebuilds' cached

echo 'main two' > "$_HTDOCS/main-AAA.js"
run; assert_fail 'changed firmware bundle, same name and size: rebuild' cached
assert_eq 'new bundle is served' 'main two' "$(cat "$C/main-AAA.js")"

echo '# changed' >> "$P/webui/patches/families/signal.sh"
run; assert_fail 'changed patches: rebuild' cached

: > "$C/main-AAA.js.gz"
run; assert_fail 'truncated file: rebuild' cached
rm "$C/.cache-key"
run; assert_fail 'no key (interrupted build): rebuild' cached

echo 999999999 > "$_PATCH_LOCK"
run; assert_ok 'stale lock is ignored' cached

# A failed forced build keeps the working copy
printf '#!/bin/sh\nexit 1\n' > "$TMP_DIR/bin/gzip"
chmod +x "$TMP_DIR/bin/gzip"
assert_fail 'failed rebuild is reported' run --force
rm "$TMP_DIR/bin/gzip"
assert_fail 'failed rebuild cleans up' test -e "$C.new"
run; assert_ok 'previous copy survives a failed rebuild' cached

test_summary 'test-patch-stock-ui'
