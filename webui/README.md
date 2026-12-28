# webui

> 📖 **[User Manual (RU)](docs/user-manual.ru.md)** — step-by-step installation, configuration, troubleshooting.

Monitoring web panel for Keenetic/Entware — service status dashboard + stock WebUI patching with custom menu and card injection.

Typical use cases:
- 📊 **Monitoring:** unified status dashboard for geo-split, smartdns-geo-conf, smartdns-redirect, sys-tune, entware-care, system (uptime, RAM, disk)
- 🎨 **Integration:** Entware Extras card on stock Keenetic dashboard + Cards Position dialog via inject.js (dashboard card + sidebar menu, `INJECT_SIDEBAR=0` turns the menu off)
- 🔌 **API:** JSON endpoints for automation and monitoring via Lua

## Installation

Requires [opkg repository](../releases/README.md) configured.

```sh
opkg install webui
```

Dependencies (`keenetic-entware-extras`, `nginx`, `nginx-mod-lua`, `logrotate`) are installed automatically.

> `config/nginx.conf`, `config/logrotate.conf`, `config/config.conf` — conffiles: preserved during `opkg upgrade`.

After installation:

```sh
# Dashboard is available immediately (postinst starts the service)
# Custom dashboard:
curl http://<router-ip>:8080/custom/

# Patched stock WebUI:
curl http://<router-ip>:8080/
```

## Removal

```sh
opkg remove webui
```

Automatically performs: nginx-webui stop, htdocs-cache removal, init script and logrotate config deletion. Logs are preserved for inspection.

## Architecture

A separate nginx instance on port `:8080`, independent of stock Keenetic httpd (:80). A patched copy of the stock UI is kept in `webui/htdocs-cache/` — no modification of original files.

```
Browser → nginx :8080
  ├── /custom/*     → static (custom dashboard, JS/CSS)
  ├── /api/*        → auth-guard.lua (session of the stock UI) → content_by_lua (api-router.lua) → shell → JSON
  ├── /auth, /rci/  → proxy_pass 127.0.0.1:80 (stock httpd, WebSocket)
  └── /*            → static webui/htdocs-cache/ (patched bundles) + @stock /usr/share/htdocs_ (flash)
                      └── patch-stock-ui.sh: inject.js + inject.css + auto-detected bundle patches
```

### Stock UI patching

On `start` (if there is no valid cached result) or `reload`, script `patch-stock-ui.sh`:

1. Copies only bundle files (`index.html`, `main-*.js`, `polyfills-*.js`, `styles-*.css`) from `/usr/share/htdocs_/` → `webui/htdocs-cache/`
2. Patches `index.html` — injects `<script>` and `<link>` tags (`inject.js`, `inject.css`)
3. Auto-detects patch family from architecture markers in the stock bundle
4. Sources `patches/families/<family>.sh` and applies patches with the runtime-detected enum
5. On any patch failure: rolls back to clean stock bundle
6. Pre-compresses bundles with gzip for `gzip_static`
7. Writes `webui/htdocs-cache/.patch-state` for `status.sh` and `.cache-key` (checksum of the stock bundles and patches)
8. nginx serves patched files from htdocs-cache/, unpatched files via `@stock` fallback from flash

The result is reused on the next start while the stock bundles and the patches are the same; only `index.html` is rewritten, because it depends on the settings. To rebuild it by hand, use the button next to Patch Set in the WebUI card, or `S80nginx-webui rebuild`.

**Auto-detection** — the script greps the stock bundle for `Xx={INTERNET:"INTERNET"` (the DashboardSection enum definition), then detects the patch **family** from architecture markers:

| Family | Marker | Firmware |
|--------|--------|----------|
| `signal` | `this.templateMap().get` | KeeneticOS 5.1.0+ |
| `setter` | `set order(e){this.elementsOrder=e}` | KeeneticOS 5.0.x |

Enum renames (minifier changes) are handled automatically — no package update needed. See [patches/README.md](patches/README.md).

## Management commands

```sh
/opt/etc/init.d/S80nginx-webui <command>
```

| Command | Action |
|---------|--------|
| `start` | Patches stock UI (`patch-stock-ui.sh`, cached) + starts nginx-webui |
| `stop` | Stops nginx-webui (the patched UI is kept) |
| `restart` | `stop` + `start` |
| `reload` | Force re-patch + `nginx -s reload` |
| `rebuild` | Force re-patch only, nginx is not touched (same as the button in the WebUI card) |
| `check` / `status` | Check status (running/not running) |

Detailed diagnostics:

```sh
/opt/keenetic-entware-extras/webui/scripts/status.sh
/opt/keenetic-entware-extras/webui/scripts/status.sh --json
```

## Configuration

Config file: `config/config.conf`

| Parameter | Default | Description |
|-----------|---------|-------------|
| `ENABLED` | `"yes"` | Enable/disable service (`"yes"` / `"no"`) |
| `LISTEN_PORT` | `8080` | nginx-webui port |
| `INJECT_SIDEBAR` | `1` | Sidebar menu injection into stock UI (0/1) |
| `DASH_POLL_INTERVAL_SEC` | `30` | Dashboard API polling interval (seconds). Replaces `DASH_POLL_INTERVAL` (ms) since 0.42.0, converted automatically |
| `PIDFILE` | `/opt/tmp/nginx-webui.pid` | PID file (tmpfs — reset on reboot) |
| `LOG_TAG` | `"kee-webui"` | Tag for logger |

> **Listen address:** generated in `config/listen.conf` during `postinst` (via `detect_router_ip`) + `listen 127.0.0.1:8080`. No hardcoded IP.

After changing config:

```sh
/opt/etc/init.d/S80nginx-webui restart
```

## API

All endpoints are served via `content_by_lua_file api-router.lua`.

Every request needs a session of the stock UI: `lua/auth-guard.lua` passes the browser cookie to the stock httpd. No session: `401`, the stock httpd does not answer: `503`. For scripts on the router use `status.sh --json` of each package, it needs no session.

### GET (status)

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/system/info` | System info (name from the stock UI, hostname, uptime, RAM, disk) |
| GET | `/api/system/zones` | Geo-zone list for dropdown (TTL 1h) |
| GET | `/api/system/dns-providers` | DNS providers for config editor (TTL 1h) |
| GET | `/api/geo-split/status` | geo-split status |
| GET | `/api/smartdns/status` | smartdns-geo-conf status |
| GET | `/api/smartdns-redirect/status` | smartdns-redirect status |
| GET | `/api/sys-tune/status` | sys-tune status |
| GET | `/api/entware-care/status` | Updates, running job, queue, results, health |
| GET | `/api/entware-care/log` | Last 300 lines of the entware-care log |
| GET | `/api/webui/status` | webui self-diagnostics |
| GET | `/api/webui/session` | `{"ok":true}` if signed in |

### POST (actions)

Return `405 Method Not Allowed` if called via non-POST.

| Method | Endpoint | Description |
|--------|----------|-------------|
| POST | `/api/geo-split/start` | Start geo-split |
| POST | `/api/geo-split/stop` | Stop geo-split |
| POST | `/api/smartdns/start` | Enable smartdns config |
| POST | `/api/smartdns/stop` | Disable smartdns config |
| POST | `/api/smartdns-redirect/start` | Start dns-redirect |
| POST | `/api/smartdns-redirect/stop` | Stop dns-redirect |
| POST | `/api/sys-tune/start` | Enable sys-tune |
| POST | `/api/sys-tune/stop` | Disable sys-tune |
| POST | `/api/entware-care/start` | Turn the automatic check on |
| POST | `/api/entware-care/stop` | Turn the automatic check and updates off |
| POST | `/api/entware-care/check` | Check for updates (background) |
| POST | `/api/entware-care/update` | Start an update or queue it: `{"target":"kee"}`, `entware`, `core` or package names |
| POST | `/api/entware-care/downgrade` | Return to the stable versions: `{"target":"webui"}`, without a body all that can |
| POST | `/api/entware-care/dismiss` | Hide a result or cancel a queued update: `{"target":"entware"}` |
| POST | `/api/entware-care/configs` | New default settings: `{"action":"diff","file":"/opt/etc/..."}`, also `keep` and `merge` with `"changes":"1,3"` |
| POST | `/api/geo-split/update-subnets` | Update subnets (background) |
| POST | `/api/geo-split/update-domains` | Update domains (background) |
| POST | `/api/webui/flush-cache` | Flush UI status cache (force fresh data) |
| POST | `/api/smartdns/flush-cache` | Flush SmartDNS persistent cache (stop + rm + restart) |

### GET/POST (configuration)

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/{service}/config` | Read current service configuration |
| POST | `/api/{service}/config` | Save configuration + restart service |

### GET (diagnostics)

Rate-limited: 1 request/sec per IP (nginx `limit_req`).

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/geo-split/route-check?host=...&from=...` | Route check to host (from: client MAC or `local`) |
| GET | `/api/smartdns/dns-check?host=...` | DNS diagnostics: zone, upstream, resolution |
| GET | `/api/geo-split/wan-paths` | WAN path list (for diagram) |
| GET | `/api/system/clients` | Client list with routing policies |
| GET | `/api/system/interfaces` | Network interfaces with labels |

### Response format

**system/info:**
```json
{"ok":true,"name":"Home Hero 4G (KN-2310)","hostname":"Keenetic-1234","uptime":"5d 3h 12m","memory":{"total_kb":262144,"available_kb":180000},"disk_opt":{"total_kb":7654321,"used_kb":1234567,"free_kb":6419754,"device":"/dev/sda1","fs":"ext4"}}
```

**status endpoints:** direct JSON from `status.sh --json`:
```json
{"running":true,"ok":true,"details":{...}}
```
An optional `"badge":{"state":"ok","text":"Up to date"}` replaces Running/Stopped on the card (`ok`, `caution`, `error`, `busy`).

**action endpoints:**
```json
{"ok":true,"output":"..."}
```

## Diagnostics (status.sh)

```sh
/opt/keenetic-entware-extras/webui/scripts/status.sh
```

Example output:

```
nginx-webui status:
  Service:
    Process:     running (pid 1234 via pidfile, RSS 2048kB) ✓
    Config:      /opt/keenetic-entware-extras/webui/config/nginx.conf ✓
    Lua module:  /opt/lib/nginx/modules/ngx_http_lua_module.so ✓
    Port:        :8080 listening ✓

  HTTP:
    Static:      GET / → 200 ✓
    API:         GET /api/system/info → 401 ✓   (works, asks for a session)

  Logrotate:
    Binary:      /opt/sbin/logrotate ✓
    Config:      /opt/etc/logrotate.d/nginx-webui ✓
    Cron daily:  /opt/etc/cron.daily/logrotate ✓

  System:
    Uptime:      5d 3h 12m ✓
    Version:     x.y.z
```

**Exit code:** `0` — all OK, `1` — issues detected (✗ in output).

## Files

| File | Purpose |
|------|---------|
| `config/config.conf` | Configuration (ENABLED, port, sidebar, poll interval) |
| `config/nginx.conf` | nginx configuration (listen, proxy, lua paths, gzip) |
| `config/logrotate.conf` | Logrotate: nginx-webui error log rotation |
| `config/listen.conf` | Listen address (generated by postinst, not a conffile) |
| `lua/auth-guard.lua` | Lua: access to /api/* with a session of the stock UI |
| `lua/api-router.lua` | Lua router: /api/* → shell commands → JSON |
| `lua/serve-index.lua` | (not used in current architecture) |
| `lua/stock-css-init.lua` | Lua: stock CSS scanning on nginx start |
| `lua/api-config.lua` | Lua: config read/save for services |
| `lua/api-data.lua` | Lua: zone/provider data endpoints |
| `lua/api-system.lua` | Lua: system info, clients, interfaces |
| `lua/api-utils.lua` | Lua: shared utilities (exec, JSON, caching) |
| `patches/families/setter.sh` | Auto-detected patch logic for setter-based Angular (5.0.x) |
| `patches/families/signal.sh` | Auto-detected patch logic for signal-based Angular (5.1.0+) |
| `scripts/patch-stock-ui.sh` | Copies stock UI to tmpfs and applies patches |
| `scripts/status.sh` | Diagnostics: process, port, config, HTTP, logrotate |
| `static/index.html` | Custom dashboard — HTML |
| `static/app.js` | Custom dashboard — JS (status cards, tabs, API) |
| `static/app-sysinfo.js` | System info dashboard section |
| `static/entware-care.js` | Entware Care card: updates, progress, health, settings review |
| `static/config-schemas.js` | Config Editor field schemas per service |
| `static/inject-dashboard.js` | Stock dashboard card rendering |
| `static/theme.js` | Light or dark theme of `/custom/`: taken from the stock UI |
| `static/i18n.js` | UI language: taken from the stock UI, `t()` and `tn()` |
| `static/lang/<code>.js` | Dictionaries, one per language |
| `static/shared.js` | Shared utilities EW.* (SERVICE_APIS, formatters, ticker, poller) |
| `static/inject.js` | Stock UI injection (sidebar, dashboard card, toggle, expand) |
| `static/inject.css` | Styles for inject.js components |
| `static/common.css` | Shared styles (update buttons, tooltips) |
| `static/layout.css` | Custom dashboard layout styles |
| `static/config-form.js` | Config form rendering (renderDropdown, renderModalForm) |
| `static/config-editor.js` | Config Editor modal lifecycle, save, reset, events |
| `static/detail-render.js` | Detail rendering helpers (shared by app.js + inject-dashboard.js) |
| `static/diagnostics.js` | Route Check & DNS Check modal UI |
| `static/diag-render.js` | Diagnostic result rendering (route + DNS) |
| `static/diag-batch.js` | Diagnostic batch table + sequential runner |
| `static/route-diagram.js` | SVG route diagram |
| `static/route-diagram.css` | SVG diagram styles |
| `static/502.html` | Error page when stock httpd is unavailable |
| `init.d/S80nginx-webui` | Init script (start/stop/restart/check/status/reload) |

## Logs

| File | Description |
|------|-------------|
| `/tmp/nginx-webui-error.log` | nginx + Lua errors (level: error, tmpfs — lost on reboot) |
| Access log | Disabled (I/O savings; diagnostics via `status.sh`) |
| `/opt/etc/logrotate.d/nginx-webui` | Logrotate config (daily, rotate 3, compress, USR1 reopen) |

## Dependencies

| Package | Type | Purpose |
|---------|------|---------|
| `keenetic-entware-extras` | Depends | Base package (shared libraries) |
| `nginx` | Depends | Web server |
| `nginx-mod-lua` | Depends | Lua module for nginx (API, init) |
| `logrotate` | Depends | Log rotation |

## For developers

### Translations

The language is the one of the stock UI: `static/i18n.js` reads `localStorage.language` and `<html lang>` and never writes the choice. The key of a text is the English text itself; a text without a translation is shown in English.

To add a text:

1. Write it in English: `EW.t('Update {name}', { name: name })`, or `EW.th(...)` when it goes into HTML, or `EW.tn(n, '{n} update', '{n} updates')` for a number. Texts of the registries (`SERVICE_APIS`, `CONFIG_SCHEMAS` and others) stay in English and are translated when shown.
2. Add it to every `static/lang/<code>.js`. For `tn()` the key is the plural and the value is the list of forms: `[one, other]`, for ru, uk and pl `[one, few, many]`.
3. Check: `node scripts/i18n-check.mjs`. `--list <code>` prints what is missing. A missing Russian text is an error, in other languages a warning.

To add a language: its code in `LANGS` (`static/i18n.js`), a new `static/lang/<code>.js` and a line in `static/502.html`.

All languages are machine translated. Corrections are welcome.

### Build

Build .ipk:

```sh
./scripts/build-ipk.sh webui
# Result: dist/webui_<ver>_all.ipk
```

Deploy without .ipk:

```sh
scp -O -r webui/ root@<router>:/opt/keenetic-entware-extras/webui/
scp -O -r lib/ root@<router>:/opt/keenetic-entware-extras/lib/
ssh root@<router> '/opt/etc/init.d/S80nginx-webui restart'
```
