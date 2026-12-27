#!/bin/sh
# Unit tests for the router name in webui/lua/api-system.lua (no nginx, no router).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

LUA=$(command -v luajit || command -v lua || true)
if [ -z "$LUA" ]; then echo 'webui-system: skipped, no lua'; exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Args: lua dir, ndmc output. Calls info() twice.
# Prints: "name" as in the JSON, number of ndmc runs, cache TTL.
cat > "$TMP/run.lua" <<'L'
package.path = arg[1] .. "/?.lua;" .. package.path
local store, runs, ttl = {}, 0, nil
ngx = { shared = { status_cache = {
    get = function(_, k) return store[k] end,
    set = function(_, k, v, t) store[k] = v; if k == "system::name" then ttl = t end end,
} } }
local utils = require("api-utils")
utils.run_cmd = function(cmd)
    if cmd:find("show version", 1, true) then runs = runs + 1; return arg[2], arg[2] ~= "", 0 end
    return "", false, 1
end
local system = require("api-system")
system.info()
print(system.info():match('"name":(.-),"hostname":') .. " " .. runs .. " " .. ttl)
L
name() { "$LUA" "$TMP/run.lua" "$ROOT/webui/lua" "$1"; }

assert_eq 'name from the stock UI, ndmc runs once' '"Home Hero 4G (KN-2310)" 1 300' "$(name '
            model: Hero 4G (KN-2310)
           device: Hero 4G
      description: Home Hero 4G (KN-2310) ')"
assert_eq 'no name: model' '"Peak (KN-2710)" 1 300' "$(name '            model: Peak (KN-2710)
      description: 
')"
assert_eq 'quotes and colon' '"a \"b\": c" 1 300' "$(name '      description: a "b": c')"
assert_eq 'UTF-8' '"Дача" 1 300' "$(name '      description: Дача')"
assert_eq 'escaped bytes' '"Да" 1 300' "$(name '      description: \xd0\x94\xd0\xb0')"
assert_eq 'no ndmc: empty, asked again sooner' '"" 1 60' "$(name '')"

test_summary 'webui-system'
