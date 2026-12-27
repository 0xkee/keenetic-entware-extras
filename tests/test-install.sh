#!/bin/sh
# Unit tests for scripts/install.sh: retry of a download, error text, footer (fake opkg).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# The installer without the last line (main "$@")
sed '$d' "$ROOT/scripts/install.sh" > "$TMP/install.sh"

# Fake opkg: fails the first $FAILS calls with the error $ERR
mkdir "$TMP/bin"
cat > "$TMP/bin/opkg" <<'O'
#!/bin/sh
echo x >> "$CALLS"
if [ "$(wc -l < "$CALLS")" -le "$FAILS" ]; then
    printf 'Collected errors:\n * %s\n * opkg_download: Check your network settings.\n' "$ERR"
    exit 1
fi
echo "Upgrading webui on root from 0.1 to 0.2..."
O
chmod +x "$TMP/bin/opkg"

# Args: failures, error, force. Prints the calls of opkg and the result lines.
run() {
    : > "$TMP/calls"
    CALLS="$TMP/calls" FAILS="$1" ERR="$2" PATH="$TMP/bin:$PATH" sh -c '
        . "$1"; RETRY_DELAY=0; FORCE=$2; _installed_versions="webui - 0.1"
        install_pkg webui || true
        echo "failed=$FAILED upgraded=$UPGRADED"' sh "$TMP/install.sh" "${3:-false}" > "$TMP/out" 2>&1
    echo "$(wc -l < "$TMP/calls" | tr -d ' ') $(tail -n 1 "$TMP/out")"
}
DL='opkg_download: Failed to download http://x/webui.ipk, wget returned 4.'

assert_eq 'no failure: one call' '1 failed=0 upgraded=1' "$(run 0 -)"
assert_eq 'short failure: second try works' '2 failed=0 upgraded=1' "$(run 1 "$DL")"
assert_eq 'download fails twice: no third try' '2 failed=1 upgraded=0' "$(run 9 "$DL")"
run 9 "$DL" >/dev/null
assert_ok 'reason is next to the mark' grep -q '❌ webui — install failed: Failed to download http://x/webui.ipk, wget returned 4.$' "$TMP/out"
assert_eq 'another error is not retried' '1 failed=1 upgraded=0' "$(run 9 'check_data_file_clashes: Package webui wants to install file /a')"
assert_eq 'checksum mismatch is retried' '2 failed=0 upgraded=1' "$(run 1 'pkg_verify: Package webui sha256sum mismatch.')"
assert_eq 'force: retried too' '2 failed=0 upgraded=0' "$(run 1 "$DL" true)"

footer() {
    sh -c '. "$1"; WEBUI_LISTEN=$2; FAILED=$3; show_summary' sh "$TMP/install.sh" "$TMP/listen.conf" "$1" > "$TMP/out"
}
footer 0
assert_fail 'no webui: no link' grep -q 'Web UI' "$TMP/out"
# shellcheck disable=SC2016  # nginx variable
printf 'listen 192.168.1.1:8080;\nset $stock_httpd http://192.168.1.1:80;\n' > "$TMP/listen.conf"
footer 1
assert_ok 'link to the web UI' grep -q '^  Web UI: http://192.168.1.1:8080/custom/$' "$TMP/out"
assert_ok 'failure: how to retry' grep -q 'Run the installer again' "$TMP/out"

test_summary 'install'
