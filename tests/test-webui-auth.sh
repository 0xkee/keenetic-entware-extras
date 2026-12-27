#!/bin/sh
# Unit tests for webui/lua/auth-guard.lua (no nginx, no router).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

# shellcheck disable=SC1091
. "$SCRIPT_DIR/testlib.sh"

LUA=$(command -v luajit || command -v lua || true)
if [ -z "$LUA" ]; then echo 'webui-auth: skipped, no lua'; exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Args: guard path, then requests "METHOD:cookie:stock status".
# Prints per request: result, number of session checks, Set-Cookie sent to the browser.
cat > "$TMP/run.lua" <<'L'
local store = {}
local cache = {
    get = function(_, k) return store[k] end,
    set = function(_, k, v) store[k] = v end,
    delete = function(_, k) store[k] = nil end,
}
local out = {}
for i = 2, #arg do
    local method, cookie, status = arg[i]:match("^(%u+):(.*):(%d+)$")
    local checks, exit = 0, nil
    ngx = {
        shared = { auth_cache = cache }, header = {}, status = 200,
        var = { http_cookie = cookie ~= "" and cookie or nil },
        md5 = function(s) return "md5:" .. s end,
        req = { get_method = function() return method end, read_body = function() end },
        location = { capture = function()
            checks = checks + 1
            return { status = tonumber(status), header = { ["Set-Cookie"] = status == "200" and "new" or nil } }
        end },
        say = function() end,
        exit = function(code) exit = code end,
    }
    dofile(arg[1])
    out[#out + 1] = (exit or "pass") .. "/" .. checks .. "/" .. (ngx.header["Set-Cookie"] or "-")
end
print(table.concat(out, " "))
L
guard() { "$LUA" "$TMP/run.lua" "$ROOT/webui/lua/auth-guard.lua" "$@"; }

assert_eq 'session: let in, cookie prolonged' 'pass/1/new' "$(guard GET:s=1:200)"
assert_eq 'no session: GET and POST refused' '401/1/- 401/1/-' "$(guard GET::401 POST::401)"
assert_eq '403 is a refusal' '401/1/-' "$(guard GET:s=1:403)"
assert_eq 'stock httpd down: closed' '503/1/- 503/1/- 503/1/-' "$(guard GET:s=1:502 POST:s=1:504 GET:s=1:302)"
assert_eq 'second GET is not checked' 'pass/1/new pass/0/-' "$(guard GET:s=1:200 GET:s=1:401)"
assert_eq 'POST is always checked' 'pass/1/new 401/1/-' "$(guard GET:s=1:200 POST:s=1:401)"
assert_eq 'refused POST drops the cached session' 'pass/1/new 401/1/- 401/1/-' "$(guard GET:s=1:200 POST:s=1:401 GET:s=1:401)"
assert_eq 'another cookie is checked' 'pass/1/new 401/1/-' "$(guard GET:s=1:200 GET:s=2:401)"
assert_eq 'refusal is not cached' '401/1/- pass/1/new' "$(guard GET:s=1:401 GET:s=1:200)"

test_summary 'webui-auth'
