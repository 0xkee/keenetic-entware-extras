-- auth-guard.lua: /api/* needs a session of the stock Keenetic UI.
-- The stock httpd checks the session, there are no users or passwords here.
-- Cookies are shared by ports, so one sign-in works on :80 and :8080.
-- Runs in the access phase of location /api/ (nginx.conf).

local CACHE_TTL = 15  -- seconds; a GET may pass this long after sign-out

local cache = ngx.shared.auth_cache
local is_get = ngx.req.get_method() == "GET"
local key = ngx.md5(ngx.var.http_cookie or "")

-- Dashboard polling: do not ask the stock httpd every time (it limits requests)
if is_get and cache:get(key) then return end

-- The body must be read before a subrequest
if not is_get then ngx.req.read_body() end

local res = ngx.location.capture("/_session_check")

if res.status == 200 then
    -- The cookie lives 5 minutes, the stock httpd prolongs it in each answer
    ngx.header["Set-Cookie"] = res.header["Set-Cookie"]
    cache:set(key, true, CACHE_TTL)
    return
end

cache:delete(key)

-- Anything but a clear answer (timeout, 5xx, redirect) means no access
local denied = res.status == 401 or res.status == 403
ngx.status = denied and 401 or 503
ngx.header["Content-Type"] = "application/json"
ngx.header["Cache-Control"] = "no-store"
ngx.say(denied and '{"ok":false,"error":"unauthorized"}' or '{"ok":false,"error":"auth unavailable"}')
return ngx.exit(ngx.status)
