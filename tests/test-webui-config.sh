#!/bin/sh
# Unit tests for saving settings in webui/lua/api-config.lua (no nginx, no router).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

LUA=$(command -v luajit || command -v lua || true)
if [ -z "$LUA" ]; then echo 'webui-config: skipped, no lua'; exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
CONF="$TMP/entware-care/config/config.conf"
mkdir -p "${CONF%/*}"

cat > "$TMP/run.lua" <<'L'
local root, base, body = arg[1], arg[2], arg[3]
package.loaded["api-utils"] = {
    base = base, shell_env = "",
    read_file = function(path)
        local f = io.open(path); if not f then return nil end
        local s = f:read("*a"); f:close(); return s
    end,
    run_cmd = function() return "", true end,
    json_escape = function(s) return s end,
}
print((dofile(root .. "/webui/lua/api-config.lua").write("entware-care", body)))
L
save() { "$LUA" "$TMP/run.lua" "$ROOT" "$TMP" "$1"; }
# The file without the header
body() { sed '1,/^$/d' "$CONF"; }

printf '# my log\nLOG_KEEP_LINES=5000\nUPDATE_HOUR=3\nCORE_PKGS="libc opkg"\n' > "$CONF"
assert_eq 'save: ok' '{"ok":true,"output":""}' "$(save '{"UPDATE_HOUR":"5","AUTO_GROUPS":"kee entware core"}')"
want='# my log
LOG_KEEP_LINES=5000
CORE_PKGS="libc opkg"
UPDATE_HOUR=5
AUTO_GROUPS="kee entware core"'
assert_eq 'save: other options and comments stay' "$want" "$(body)"
save '{"UPDATE_HOUR":"5","AUTO_GROUPS":"kee entware core"}' > /dev/null
assert_eq 'save again: nothing is doubled' "$want" "$(body)"
assert_eq 'save again: one header' '1' "$(grep -c 'Auto-generated' "$CONF")"
save '{}' > /dev/null
assert_eq 'all defaults: other options stay' '# my log
LOG_KEEP_LINES=5000
CORE_PKGS="libc opkg"' "$(body)"
printf 'UPDATE_HOUR=3\n' > "$CONF"
save '{"UPDATE_HOUR":"5"}' > /dev/null
save '{}' > /dev/null
assert_eq 'all defaults, nothing else: no file' 'no' "$([ -f "$CONF" ] && echo yes || echo no)"
save '{"UPDATE_HOUR":"5"}' > /dev/null
assert_eq 'no file before' 'UPDATE_HOUR=5' "$(body)"

test_summary 'webui-config'
