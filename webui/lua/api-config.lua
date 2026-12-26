-- api-config.lua: config CRUD handlers for keenetic-entware-extras WebUI.
-- Provides read_config / write_config for all registered services.
-- Compatible with LuaJIT (nginx-mod-lua / OpenResty).

local utils = require("api-utils")

local read_file = utils.read_file
local run_cmd = utils.run_cmd
local json_escape = utils.json_escape
local base = utils.base
local shell_env = utils.shell_env

local M = {}

--- Config file registry: service → {defaults, config, restart_cmd, keys}.
local config_registry = {
    ["geo-split"] = {
        defaults = base .. "/geo-split/config/defaults.conf",
        config   = base .. "/geo-split/config/config.conf",
        -- Invalidate merged subnet cache before restart: zone may have changed,
        -- forces re-merge from current GEO_ZONE on next start (local files only, fast).
        restart  = "rm -f " .. base .. "/geo-split-data/lists/merged-subnets.txt; " .. base .. "/geo-split/init.d/S99geo-split restart 2>&1",
        keys     = { "GEO_ZONE", "ROUTE_OUT", "ROUTE_GW", "ROUTE_IN", "SUBNET_URL",
                     "SUBNET_LOADER", "SUBNET_AGGREGATE", "DOMAINS_UPDATE_INTERVAL",
                     "DNS_FULL_RESOLVER_PORT", "MAX_CACHE_AGE", "DOWNLOAD_INTERFACES" }
    },
    ["smartdns"] = {
        defaults = base .. "/smartdns-geo-conf/config/defaults.conf",
        config   = base .. "/smartdns-geo-conf/config/config.conf",
        restart  = "/opt/etc/init.d/S37smartdns-conf restart 2>&1",
        keys     = { "DNS_ZONE", "ZONE_DNS_PROVIDER", "ZONE_DNS_INTERFACE",
                     "OTHER_DNS_PROVIDER", "OTHER_DNS_INTERFACES",
                     "DNS_TRANSPORT" }
    },
    ["smartdns-redirect"] = {
        defaults = base .. "/smartdns-redirect/config/defaults.conf",
        config   = base .. "/smartdns-redirect/config/config.conf",
        restart  = base .. "/smartdns-redirect/init.d/S39smartdns-redirect restart 2>&1",
        keys     = { "UPSTREAM_PORT", "INTERFACES", "REDIRECT_MODE", "WATCHDOG_SERVICE", "PRESERVE_FILTER_PROFILES" }
    },
    ["webui"] = {
        defaults = base .. "/webui/config/defaults.conf",
        config   = base .. "/webui/config/config.conf",
        restart  = "exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- 10>&- 11>&- 12>&- 13>&- 14>&- 15>&-; " .. base .. "/webui/init.d/S80nginx-webui restart >/dev/null 2>&1",
        keys     = { "LISTEN_PORT", "INJECT_SIDEBAR", "DASH_POLL_INTERVAL_SEC", "NGINX_WORKERS" }
    },
    ["sys-tune"] = {
        defaults = base .. "/sys-tune/config/defaults.conf",
        config   = base .. "/sys-tune/config/config.conf",
        restart  = base .. "/sys-tune/init.d/S01sys-tune restart 2>&1",
        keys     = { "ZRAM_SIZE", "ZRAM_ALGO" }
    },
    ["entware-care"] = {
        defaults = base .. "/entware-care/config/defaults.conf",
        config   = base .. "/entware-care/config/config.conf",
        restart  = base .. "/entware-care/scripts/entware-care.sh schedule 2>&1",
        keys     = { "UPDATE_HOUR", "CHECK_EVERY_DAYS", "AUTO_GROUPS" },
        channel  = base .. "/entware-care/scripts/entware-care.sh channel "
    }
}

--- Parse shell config file (KEY=VALUE or KEY="VALUE") into table.
-- @param path string — file path
-- @param keys table — allowed keys to extract
-- @return table
local function parse_shell_config(path, keys)
    local result = {}
    local content = read_file(path)
    if not content then return result end

    local allowed = {}
    for _, k in ipairs(keys) do allowed[k] = true end

    for line in content:gmatch("[^\n]+") do
        -- Skip comments and empty lines
        if not line:match("^%s*#") and not line:match("^%s*$") then
            local key, val = line:match("^%s*([A-Z_][A-Z0-9_]*)%s*=%s*(.*)$")
            if key and allowed[key] then
                -- Strip quotes
                val = val:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
                result[key] = val
            end
        end
    end
    return result
end

--- Update channel of our packages. Lives in opkg.conf, not in config.conf:
-- the installer changes it too.
-- @return string — "stable", "dev" or "" (the repository is not ours)
local function read_channel()
    for line in (read_file("/opt/etc/opkg.conf") or ""):gmatch("[^\n]+") do
        local channel = line:match("^src/gz kee https://0xkee%.github%.io/keenetic%-entware%-extras/(%l+)/?%s*$")
        if channel == "stable" or channel == "dev" then return channel end
    end
    return ""
end

--- Read merged config (defaults + overrides) for a service.
-- Returns both current (merged) values and raw defaults for reset/diff logic.
-- @param svc_id string
-- @return string — JSON with config + defaults
function M.read(svc_id)
    local reg = config_registry[svc_id]
    if not reg then
        return '{"ok":false,"error":"unknown service"}'
    end

    -- Parse defaults first, then override with config.conf
    local defaults = parse_shell_config(reg.defaults, reg.keys)
    local overrides = parse_shell_config(reg.config, reg.keys)
    local config = {}
    for _, key in ipairs(reg.keys) do
        config[key] = overrides[key] or defaults[key] or ""
    end

    -- Build JSON for config and defaults
    local cfg_items = {}
    local def_items = {}
    for _, key in ipairs(reg.keys) do
        cfg_items[#cfg_items + 1] = '"' .. key .. '":"' .. json_escape(config[key]) .. '"'
        def_items[#def_items + 1] = '"' .. key .. '":"' .. json_escape(defaults[key] or "") .. '"'
    end
    if reg.channel then
        cfg_items[#cfg_items + 1] = '"UPDATE_CHANNEL":"' .. read_channel() .. '"'
        def_items[#def_items + 1] = '"UPDATE_CHANNEL":"stable"'
    end

    return '{"ok":true,"config":{' .. table.concat(cfg_items, ",") .. '},"defaults":{' .. table.concat(def_items, ",") .. '}}'
end

--- Lines of config.conf that the form does not manage: options that are not
-- in the form, comments. Without our own header and blank lines.
-- @param path string — config.conf
-- @param keys table — keys of the form
-- @return table — lines as they are in the file
local function unmanaged_lines(path, keys)
    local managed = {}
    for _, k in ipairs(keys) do managed[k] = true end

    local result = {}
    for line in (read_file(path) or ""):gmatch("[^\n]+") do
        local key = line:match("^%s*([A-Z_][A-Z0-9_]*)%s*=")
        local skip = managed[key or ""] or line:match("^%s*$") or line:match("^#!")
            or line:match("^# Auto%-generated by WebUI") or line:match("^# Last modified: ")
            or line:match("^# shellcheck disable=SC2034")
        if not skip then result[#result + 1] = line end
    end
    return result
end

--- Write config.conf for a service and restart.
-- @param svc_id string
-- @param body string — raw request body (JSON)
-- @return string — JSON response
function M.write(svc_id, body)
    local reg = config_registry[svc_id]
    if not reg then
        return '{"ok":false,"error":"unknown service"}'
    end

    -- Parse JSON body manually (no cjson dependency)
    local values = {}
    for _, key in ipairs(reg.keys) do
        -- Extract "KEY":"VALUE" from JSON
        local pattern = '"' .. key .. '"%s*:%s*"([^"]*)"'
        local val = body:match(pattern)
        if val then
            -- Unescape basic JSON escapes
            val = val:gsub("\\n", "\n"):gsub("\\t", "\t"):gsub('\\"', '"'):gsub("\\\\", "\\")
            values[key] = val
        end
    end

    -- Generic port validation: any key ending with _PORT must be 0-65535.
    -- 0 is allowed as a sentinel value meaning "auto-detect" (e.g. SMARTDNS_PORT=0).
    for _, key in ipairs(reg.keys) do
        if values[key] and key:match("_PORT$") then
            local port = tonumber(values[key])
            if not port or port < 0 or port > 65535 then
                return '{"ok":false,"error":"invalid ' .. key .. ' (must be 0-65535)"}'
            end
        end
    end

    -- Validate DASH_POLL_INTERVAL_SEC (integer seconds, 1-86400)
    if values.DASH_POLL_INTERVAL_SEC then
        local sec = tonumber(values.DASH_POLL_INTERVAL_SEC)
        if not values.DASH_POLL_INTERVAL_SEC:match("^[1-9]%d*$") or sec > 86400 then
            return '{"ok":false,"error":"invalid DASH_POLL_INTERVAL_SEC (must be 1-86400 seconds)"}'
        end
    end

    -- Validate ZRAM_SIZE ("" = auto by RAM, 0 = off, MB) and ZRAM_ALGO
    if values.ZRAM_SIZE and values.ZRAM_SIZE ~= "" then
        local n = tonumber(values.ZRAM_SIZE)
        if not values.ZRAM_SIZE:match("^%d+$") or n > 1024 then
            return '{"ok":false,"error":"invalid ZRAM_SIZE (empty = auto, 0 = off, MB up to 1024)"}'
        end
    end
    if values.ZRAM_ALGO and not ({ lzo = true, ["lzo-rle"] = true, lz4 = true, deflate = true, zstd = true })[values.ZRAM_ALGO] then
        return '{"ok":false,"error":"invalid ZRAM_ALGO (lzo, deflate, zstd)"}'
    end

    -- Validate entware-care settings
    if values.UPDATE_HOUR and (not values.UPDATE_HOUR:match("^%d%d?$") or tonumber(values.UPDATE_HOUR) > 23) then
        return '{"ok":false,"error":"invalid UPDATE_HOUR (must be 0-23)"}'
    end
    if values.CHECK_EVERY_DAYS and (not values.CHECK_EVERY_DAYS:match("^[1-9]%d?%d?$") or tonumber(values.CHECK_EVERY_DAYS) > 365) then
        return '{"ok":false,"error":"invalid CHECK_EVERY_DAYS (must be 1-365)"}'
    end
    if values.AUTO_GROUPS and not ({ [""] = true, ["kee"] = true, ["kee entware"] = true, ["kee entware core"] = true })[values.AUTO_GROUPS] then
        return '{"ok":false,"error":"invalid AUTO_GROUPS"}'
    end

    -- Validate NGINX_WORKERS ("" = auto by RAM, "auto" = CPU cores, or 1-16).
    -- Passed to nginx via -g by S80nginx-webui — invalid value = webui won't start.
    if values.NGINX_WORKERS and values.NGINX_WORKERS ~= "" and values.NGINX_WORKERS ~= "auto" then
        local n = tonumber(values.NGINX_WORKERS)
        if not n or n < 1 or n > 16 or n ~= math.floor(n) or not values.NGINX_WORKERS:match("^%d+$") then
            return '{"ok":false,"error":"invalid NGINX_WORKERS (empty, auto or 1-16)"}'
        end
    end

    -- Channel first: if it cannot be changed, nothing is saved
    local channel = reg.channel and body:match('"UPDATE_CHANNEL"%s*:%s*"([^"]*)"') or ""
    if channel ~= "" and channel ~= read_channel() then
        if channel ~= "stable" and channel ~= "dev" then
            return '{"ok":false,"error":"invalid UPDATE_CHANNEL"}'
        end
        local output, ok = run_cmd(reg.channel .. channel .. " --background 2>&1")
        if not ok then
            return '{"ok":false,"error":"' .. json_escape((output:gsub("%s+$", ""))) .. '"}'
        end
    end

    -- If no values differ from defaults and nothing else is there, remove config.conf
    local kept = unmanaged_lines(reg.config, reg.keys)
    if not next(values) and #kept == 0 then
        os.remove(reg.config)
    else
        -- Write config.conf: the lines the form does not manage, then non-default overrides
        local lines = {
            "#!/opt/bin/sh",
            "# Auto-generated by WebUI config editor.",
            '# Last modified: ' .. os.date("%Y-%m-%d %H:%M:%S"),
            "# shellcheck disable=SC2034",
            ""
        }
        for _, line in ipairs(kept) do lines[#lines + 1] = line end
        for _, key in ipairs(reg.keys) do
            if values[key] then
                local v = values[key]
                if v:match("%s") then
                    lines[#lines + 1] = key .. '="' .. v .. '"'
                else
                    lines[#lines + 1] = key .. '=' .. v
                end
            end
        end
        lines[#lines + 1] = ""

        local f = io.open(reg.config, "w")
        if not f then
            return '{"ok":false,"error":"cannot write config file"}'
        end
        f:write(table.concat(lines, "\n"))
        f:close()
    end

    -- Restart service
    -- webui requires deferred restart (background & doesn't work from io.popen in nginx-lua)
    if svc_id == "webui" then
        local restart_cmd = shell_env .. " " .. reg.restart
        ngx.timer.at(1, function()
            os.execute(restart_cmd)
        end)
        return '{"ok":true,"output":"restarting"}'
    end
    local output, ok, _ = run_cmd(reg.restart)
    output = output:gsub("%s+$", "")
    if ok then
        return '{"ok":true,"output":"' .. json_escape(output) .. '"}'
    else
        return '{"ok":true,"restarted":false,"output":"' .. json_escape(output) .. '"}'
    end
end

return M
