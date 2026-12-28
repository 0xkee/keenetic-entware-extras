// shared.js — Shared utilities for Entware Extras WebUI.
// Used by both inject.js (stock Keenetic page) and app.js (custom iframe page).
// Depends on: i18n.js (EW_I18N).
"use strict";

window.EW = (function() {

    var t = EW_I18N.t, tn = EW_I18N.tn;

    // Texts in the registries are English, t() is applied when they are shown:
    // the language may change while the page is open.

    /** Service registry — single source of truth for IDs, labels, URLs, API endpoints.
     *  Labels are names and are not translated. */
    var SERVICE_APIS = [
        { id: 'geo-split',         label: 'Geo-Split',       desc: 'Policy-based geographic split routing',      url: '/custom/#geo-split',        api: '/api/geo-split/status' },
        { id: 'smartdns',          label: 'SmartDNS Geo-Config',  desc: 'Geo-zone DNS splitting (configurable zones)', url: '/custom/#smartdns',          api: '/api/smartdns/status' },
        { id: 'smartdns-redirect', label: 'DNS Redirect',     desc: 'Transparent DNS redirect for local networks', url: '/custom/#smartdns-redirect', api: '/api/smartdns-redirect/status' },
        { id: 'sys-tune',          label: 'System Tune',      desc: 'System improvements (zram swap)',            url: '/custom/#sys-tune',          api: '/api/sys-tune/status' },
        { id: 'entware-care',      label: 'Entware Care',     desc: 'Package updates with automatic rollback, health', url: '/custom/#entware-care',      api: '/api/entware-care/status' },
        { id: 'webui',             label: 'WebUI',            desc: 'Entware Extras web dashboard',               url: '/custom/#webui',             api: '/api/webui/status' },
    ];

    /** Detail keys whose numeric values are seconds — formatted and live-ticked. */
    var TIMER_KEYS = { subnet_freshness: 1, domain_freshness: 1 };

    /** Updatable detail keys → POST action config.
     *  String values are shorthand for { url: ... , tooltip: 'Force Reload' }.
     *  Object values may override tooltip text. */
    var UPDATE_ACTIONS = {
        'geo_zone':       '/api/geo-split/update-subnets',
        'domain_sources': '/api/geo-split/update-domains',
        'smartdns:cache': { url: '/api/smartdns/flush-cache', tooltip: 'Flush DNS Cache' },
        'webui:cache':    { url: '/api/webui/flush-cache', tooltip: 'Flush UI Cache' },
        'webui:patch_set': { url: '/api/webui/rebuild-ui', tooltip: 'Rebuild patched UI' }
    };

    /** Detail keys whose string values contain Linux device names.
     *  Used by parseDetails to humanize interface names for UI display.
     *  Types: 'space-list' = space-separated devs,
     *         'single-suffix' = "dev (auto)" or "dev",
     *         'prefixed-lines' = multiline "dev: description",
     *         'gateway' = "via IP" | "scope link" | "none". */
    var IFACE_DETAIL_KEYS = {
        route_in: 'space-list',
        route_out: 'single-suffix',
        other_interfaces: 'space-list',
        zone_interface: 'space-list',
        interfaces: 'space-list',
        gateway: 'gateway'
    };

    /** Special config keywords that look like device names but aren't.
     *  Mapped to human labels for UI display. */
    var IFACE_SPECIAL = { 'auto': 'Auto (ISP detect)', 'default': 'Default route', 'direct': 'Direct (ISP)', '*': 'All Tunnels (*)' };

    /** sessionStorage key: where to return after the stock sign-in (see inject.js) */
    var RETURN_KEY = 'ew-return';
    var RETURN_MAX_AGE = 600000;   // ms

    /** Session lost on a /custom/ page: open the stock UI, it shows the sign-in page. */
    function _goToSignIn() {
        if (window.top !== window) {
            window.top.location.replace('/');
            return;
        }
        try {
            sessionStorage.setItem(RETURN_KEY, JSON.stringify({ hash: location.hash, ts: Date.now() }));
        } catch (_) { /* no storage: sign-in works, only without the return */ }
        location.replace('/');
    }

    /**
     * fetch() for /api/*. On 401 a /custom/ page goes to the stock sign-in;
     * on stock pages the stock UI handles the lost session itself.
     * @returns {Promise<Response>}
     */
    function apiFetch(url, opts) {
        return fetch(url, opts).then(function(r) {
            if (r.status === 401 && location.pathname.indexOf('/custom/') === 0) _goToSignIn();
            return r;
        });
    }

    /**
     * Stock page opened by _goToSignIn(): go back once the user has signed in.
     * Called periodically by inject.js.
     */
    function returnAfterSignIn() {
        var hash;
        try {
            var mark = JSON.parse(sessionStorage.getItem(RETURN_KEY));
            if (!mark) return;
            if (!(Date.now() - mark.ts < RETURN_MAX_AGE)) {
                sessionStorage.removeItem(RETURN_KEY);
                return;
            }
            hash = String(mark.hash || '').replace(/^#?/, '#');
        } catch (_) { return; }
        if (location.pathname === '/login') return;
        fetch('/api/webui/session', { cache: 'no-store' }).then(function(r) {
            if (!r.ok) return;
            sessionStorage.removeItem(RETURN_KEY);
            location.replace('/custom/' + hash);
        }).catch(function() { /* next tick */ });
    }

    /**
     * Eagerly load interface label map from backend.
     * Populates window._ewIfaceMap (dev → human label).
     * Safe to call multiple times — returns cached promise.
     * Reactively invalidated by _scheduleIfaceMapReload() when an unknown
     * tunnel interface is encountered during rendering.
     * @returns {Promise}
     */
    var _ifaceMapPromise = null;
    function loadIfaceMap() {
        if (_ifaceMapPromise) return _ifaceMapPromise;
        _ifaceMapPromise = apiFetch('/api/system/interfaces', { cache: 'no-store' })
            .then(function(r) { return r.ok ? r.json() : null; })
            .then(function(data) {
                if (data && data.interfaces) {
                    var map = {};
                    for (var i = 0; i < data.interfaces.length; i++) {
                        var ifc = data.interfaces[i];
                        map[ifc.id || ifc.name] = ifc.label || ifc.description || ifc.id || ifc.name || '';
                    }
                    window._ewIfaceMap = map;
                    window._ewIfaceData = data.interfaces;
                }
                return data;
            }).catch(function() { return null; });
        return _ifaceMapPromise;
    }

    /**
     * Schedule a lazy reload of the interface label map.
     * Called when a tunnel device name is not found in _ewIfaceMap —
     * indicates the map is stale (new interface appeared since last load).
     * Debounced: batches multiple misses within 200ms into a single fetch.
     */
    var _ifaceReloadTimer = null;
    function _scheduleIfaceMapReload() {
        if (_ifaceReloadTimer) return;
        _ifaceReloadTimer = setTimeout(function() {
            _ifaceReloadTimer = null;
            _ifaceMapPromise = null;
            loadIfaceMap();
        }, 200);
    }

    /**
     * Format device name for UI: "Human Label (dev)" when label is known,
     * or just "dev" when no label available. Handles special keywords.
     * If a tunnel device is missing from a loaded map, schedules a lazy reload.
     * @param {string} dev - Linux device name (e.g. "br0", "nwg0")
     * @returns {string}
     */
    function ifaceLabelFull(dev) {
        if (!dev) return '';
        if (IFACE_SPECIAL[dev]) return t(IFACE_SPECIAL[dev]);
        var map = window._ewIfaceMap;
        var label = (map && map[dev]) ? map[dev] : null;
        if (!label && map && isTunnelIface(dev)) _scheduleIfaceMapReload();
        return label ? label + ' (' + dev + ')' : dev;
    }

    /**
     * Format device name for stock dashboard: human label only, no (dev).
     * If a tunnel device is missing from a loaded map, schedules a lazy reload.
     * @param {string} dev - Linux device name
     * @returns {string}
     */
    function _ifaceLabelShort(dev) {
        if (!dev) return '';
        if (IFACE_SPECIAL[dev]) return t(IFACE_SPECIAL[dev]);
        var map = window._ewIfaceMap;
        if (map && map[dev]) return map[dev];
        if (map && isTunnelIface(dev)) _scheduleIfaceMapReload();
        return dev;
    }

    /**
     * Humanize a space-separated list of device names.
     * Each device on its own line with label.
     * @param {string} val - e.g. "br0 br1"
     * @param {boolean} showDev - include (dev) in output
     * @returns {string} - e.g. "Home network (br0)\nGuest (br1)"
     */
    function _humanizeIfaceList(val, showDev) {
        var fn = showDev ? ifaceLabelFull : _ifaceLabelShort;
        var devs = val.split(/\s+/).filter(function(s) { return s; });
        return devs.map(fn).join('\n');
    }

    /**
     * Humanize route_out value.
     * Custom (showDev=true):  "lte_br1 (auto)" → "Beeline 4G (lte_br1, auto)"
     * Stock  (showDev=false): "lte_br1 (auto)" → "Beeline 4G"
     * @param {string} val - e.g. "lte_br1 (auto)" or "lte_br1" or "detached"
     * @param {boolean} showDev - include (dev) in output
     * @returns {string}
     */
    function _humanizeRouteOut(val, showDev) {
        var suffix = '';
        var core = val;
        var m = val.match(/^(.*?)\s*\(([^)]+)\)$/);
        if (m) {
            core = m[1].trim();
            suffix = m[2].trim();
        }
        if (!core || core === 'detached' || core === '\u2014') return val;
        var fn = showDev ? ifaceLabelFull : _ifaceLabelShort;
        var devs = core.split(/\s+/).filter(Boolean);
        var labeled = devs.map(fn);
        // Single dev with suffix: integrate into brackets or hide
        if (suffix && labeled.length === 1) {
            var lbl = labeled[0];
            if (!showDev) return lbl;
            // Custom: "Beeline 4G (lte_br1, auto)" or "lte_br1 (auto)"
            if (lbl.charAt(lbl.length - 1) === ')') {
                return lbl.slice(0, -1) + ', ' + suffix + ')';
            }
            return lbl + ' (' + suffix + ')';
        }
        // Multiple devs: each on own line, suffix as separate line
        if (suffix && showDev) labeled.push(suffix);
        return labeled.join('\n');
    }

    /**
     * Humanize multiline rules: "br0: #1000 domains" → "Home network (br0): #1000 domains".
     * Preserves leading "!" prefix for error lines.
     * @param {string} val - multiline rules string
     * @param {boolean} showDev - include (dev) in output
     * @returns {string}
     */
    function _humanizeRulesLines(val, showDev) {
        var fn = showDev ? ifaceLabelFull : _ifaceLabelShort;
        return val.split('\n').map(function(line) {
            var prefix = '';
            var rest = line;
            if (rest.charAt(0) === '!') {
                prefix = '!';
                rest = rest.substring(1);
            }
            var colonIdx = rest.indexOf(':');
            if (colonIdx === -1) return line;
            var dev = rest.substring(0, colonIdx).trim();
            var desc = rest.substring(colonIdx);
            return prefix + fn(dev) + desc;
        }).join('\n');
    }

    /**
     * Humanize gateway value.
     * "scope link" → "Direct", "none" → "—".
     * @param {string} val
     * @returns {string}
     */
    function _humanizeGateway(val) {
        if (val === 'scope link') return t('Direct (scope link)');
        if (val === 'none') return '\u2014';
        return val;
    }

    /**
     * Apply interface label humanization to a detail value if its key
     * is in IFACE_DETAIL_KEYS and the iface map is loaded.
     * @param {string} key - detail key
     * @param {*} val - detail value (string expected)
     * @param {boolean} showDev - include (dev) in output (default: true)
     * @returns {*} - humanized value or original
     */
    function _humanizeIfaceDetail(key, val, showDev) {
        var type = IFACE_DETAIL_KEYS[key];
        if (!type || typeof val !== 'string') return val;
        if (type === 'gateway') return _humanizeGateway(val);
        if (!window._ewIfaceMap) return val;
        switch (type) {
            case 'space-list': return _humanizeIfaceList(val, showDev);
            case 'single-suffix': return _humanizeRouteOut(val, showDev);
            case 'prefixed-lines': return _humanizeRulesLines(val, showDev);
            default: return val;
        }
    }

    /**
     * Format seconds as stock Keenetic uptime: "N DAYS HH:MM:SS" or "HH:MM:SS".
     * @param {number} totalSeconds
     * @returns {string}
     */
    function formatUptimeStock(totalSeconds) {
        var days = Math.floor(totalSeconds / 86400);
        var hours = Math.floor((totalSeconds % 86400) / 3600);
        var mins = Math.floor((totalSeconds % 3600) / 60);
        var secs = Math.floor(totalSeconds % 60);
        var hms = ('0' + hours).slice(-2) + ':' +
                  ('0' + mins).slice(-2) + ':' +
                  ('0' + secs).slice(-2);
        if (days > 0) {
            return tn(days, '{n} DAY', '{n} DAYS') + ' ' + hms;
        }
        return hms;
    }

    /** Fields with the same key but another meaning in each service. */
    var FIELD_LABELS = {
        'geo-split:rules': 'Routes (ip rule)',
        'smartdns:rules': 'DNS Rules',
        'smartdns-redirect:rules': 'NAT Rules'
    };

    /**
     * Label of a field: its snake_case key in Title Case, translated if known.
     * @param {string} key
     * @param {string} [serviceId]
     * @returns {string}
     */
    function formatKey(key, serviceId) {
        return t(FIELD_LABELS[serviceId + ':' + key] || key.replace(/_/g, ' ').replace(/\b\w/g, function(c) { return c.toUpperCase(); }));
    }

    /**
     * Format a boolean value: true → "Ok", false → "Fail".
     * @param {boolean} val
     * @returns {string}
     */
    function formatBool(val) {
        return val ? 'Ok' : 'Fail';
    }

    /**
     * Create a polling timer that can be started and stopped.
     * @param {Function} fetchFn - function to call on each tick
     * @param {number} interval - polling interval in ms
     * @param {Function} [afterStop] - optional cleanup callback after stop
     * @returns {{start: Function, stop: Function, isRunning: Function}}
     */
    function createPoller(fetchFn, interval, afterStop) {
        var timerId = null;
        return {
            start: function() {
                if (timerId) return;
                timerId = setInterval(fetchFn, interval);
            },
            stop: function() {
                if (!timerId) return;
                clearInterval(timerId);
                timerId = null;
                if (afterStop) afterStop();
            },
            isRunning: function() { return timerId !== null; }
        };
    }

    /**
     * Create a 1-second ticker for live uptime counters and freshness fields.
     * Manages baselines internally; calls uptimeCallback(id, currentSeconds, extra)
     * for each tracked service, and updates DOM [data-freshness-key] elements.
     * @param {Function} uptimeCallback - (id, currentSeconds, extra) per service
     * @returns {{start, stop, setUptimeBaseline, removeUptimeBaseline, setFreshnessBaseline, hasBaselines}}
     */
    function createTicker(uptimeCallback) {
        var timerId = null;
        var uptimeBaselines = {};
        var freshnessBaselines = {};

        function tick() {
            var now = Date.now();
            for (var id in uptimeBaselines) {
                var bl = uptimeBaselines[id];
                var elapsed = Math.floor((now - bl.timestamp) / 1000);
                uptimeCallback(id, bl.seconds + elapsed, bl.extra);
            }
            for (var fkey in freshnessBaselines) {
                var fbl = freshnessBaselines[fkey];
                var fcurrent = fbl.seconds + Math.floor((now - fbl.timestamp) / 1000);
                var fEl = document.querySelector('[data-freshness-key="' + fkey + '"]');
                if (fEl) fEl.textContent = formatUptimeStock(fcurrent);
            }
        }

        return {
            start: function() {
                if (timerId) return;
                timerId = setInterval(tick, 1000);
            },
            stop: function() {
                if (timerId) { clearInterval(timerId); timerId = null; }
                uptimeBaselines = {};
                freshnessBaselines = {};
            },
            setUptimeBaseline: function(id, seconds, extra) {
                uptimeBaselines[id] = { seconds: seconds, timestamp: Date.now(), extra: extra };
            },
            removeUptimeBaseline: function(id) {
                delete uptimeBaselines[id];
            },
            setFreshnessBaseline: function(key, seconds) {
                freshnessBaselines[key] = { seconds: seconds, timestamp: Date.now() };
            },
            hasBaselines: function() {
                return Object.keys(uptimeBaselines).length > 0;
            }
        };
    }

    /**
     * Parse detail entries from a status API response into structured objects.
     * Common logic for both inject.js (grid) and app.js (list) rendering.
     * @param {Object} details - data.details from status API
     * @param {Object} [opts]
     * @param {Object} [opts.skipKeys] - keys to skip entirely (default: {uptime:1})
     * @param {boolean} [opts.isRunning] - affects red error highlighting (default: true)
     * @param {boolean} [opts.showDev] - include (dev) in humanized interface labels (default: true)
     * @param {Object} [opts.checks] - checks map from backend (ok/warn/fail per key)
     * @returns {Array<{isSpacer?:boolean, key:string, label:string, value:string,
     *   lines?:Array<{text:string, isError:boolean}>, isError:boolean, isWarning:boolean,
     *   isTimer:boolean, freshnessKey:string|null, updateAction:string|null}>}
     */
    function parseDetails(details, opts) {
        opts = opts || {};
        var skipKeys = opts.skipKeys || { uptime: 1 };
        var isRunning = opts.isRunning !== false;
        var showDev = opts.showDev !== false;
        var checks = opts.checks || null;
        var entries = [];
        var keys = Object.keys(details);

        for (var i = 0; i < keys.length; i++) {
            var key = keys[i];
            if (skipKeys[key]) continue;

            if (key.charAt(0) === '_') {
                entries.push({ isSpacer: true });
                continue;
            }

            var val = details[key];
            if (val === '' || val === null || val === undefined) continue;

            var check = (checks && checks[key]) || null;
            var isError = false;
            var isWarning = false;

            if (typeof val === 'boolean') {
                val = formatBool(val);
            } else if (typeof val === 'number' && val === 0 && TIMER_KEYS[key] && check === 'fail') {
                // Timer key with 0 value and explicit fail → show dash
                val = '\u2014';
            }

            // Humanize interface device names for UI display (e.g. "br0" → "Home network (br0)")
            var rawVal = val;
            val = _humanizeIfaceDetail(key, val, showDev);

            // Determine color: checks takes priority over type-based fallback
            if (check && isRunning) {
                if (check === 'fail') {
                    isError = true;
                } else if (check === 'warn') {
                    isWarning = true;
                }
                // check === 'ok' → no highlight
            } else if (!check) {
                // Fallback: type-based detection (backward compat)
                if (typeof details[key] === 'boolean' && !details[key] && isRunning) {
                    isError = true;
                } else if (typeof details[key] === 'number' && details[key] === 0 && isRunning) {
                    isError = true;
                }
            }

            var isTimer = typeof details[key] === 'number' && !!TIMER_KEYS[key];
            if (isTimer && typeof val === 'number') val = formatUptimeStock(val);

            var strVal = String(val);
            var lines = null;
            if (strVal.indexOf('\n') !== -1) {
                lines = strVal.split('\n').map(function(line) {
                    if (line.charAt(0) === '!') {
                        return { text: line.substring(1), isError: isRunning };
                    }
                    return { text: line, isError: false };
                });
            }

            var actionCfg = (opts.serviceId ? UPDATE_ACTIONS[opts.serviceId + ':' + key] : null) || UPDATE_ACTIONS[key] || null;
            var updateUrl = null;
            var updateTooltip = null;
            if (actionCfg) {
                if (typeof actionCfg === 'string') {
                    updateUrl = actionCfg;
                    updateTooltip = t('Force Reload');
                } else {
                    updateUrl = actionCfg.url;
                    updateTooltip = t(actionCfg.tooltip || 'Force Reload');
                }
            }

            // Short value for summary mode: human label without (dev), newlines → ", "
            var shortValue = null;
            if (showDev && IFACE_DETAIL_KEYS[key] && typeof rawVal === 'string') {
                var sv = _humanizeIfaceDetail(key, rawVal, false);
                if (sv !== rawVal) shortValue = String(sv).replace(/\n/g, ', ');
            }

            entries.push({
                key: key,
                label: formatKey(key, opts.serviceId),
                value: strVal,
                rawValue: (IFACE_DETAIL_KEYS[key] && typeof rawVal === 'string') ? rawVal : null,
                shortValue: shortValue,
                lines: lines,
                isError: isError,
                isWarning: isWarning,
                isTimer: isTimer,
                freshnessKey: TIMER_KEYS[key] ? key : null,
                updateAction: updateUrl,
                updateTooltip: updateTooltip
            });
        }
        return entries;
    }

    /**
     * Shorten a hostname to its registrable (2nd-level) domain.
     * E.g. "common.dot.dns.yandex.net" → "yandex.net",
     *      "dns10.quad9.net" → "quad9.net", "dns.google" → "dns.google".
     * @param {string} host
     * @returns {string}
     */
    function shortDomain(host) {
        var parts = host.split('.');
        return parts.length <= 2 ? host : parts.slice(-2).join('.');
    }

    /**
     * Escape HTML special characters for safe insertion into DOM.
     * @param {string} str
     * @returns {string}
     */
    function escapeHtml(str) {
        return String(str).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    }

    /**
     * Find service definition by ID.
     * @param {string} id - service id (e.g. 'geo-split')
     * @returns {Object|null}
     */
    function getService(id) {
        for (var i = 0; i < SERVICE_APIS.length; i++) {
            if (SERVICE_APIS[i].id === id) return SERVICE_APIS[i];
        }
        return null;
    }

    /**
     * Check if any detail field is boolean false.
     * @param {Object} details - data.details from status API
     * @returns {boolean}
     */
    function hasFailField(details) {
        if (!details) return false;
        var keys = Object.keys(details);
        for (var i = 0; i < keys.length; i++) {
            if (details[keys[i]] === false) return true;
        }
        return false;
    }

    /**
     * Summarize check results: detect any fail or warn values.
     * Shared between inject.js (stock card) and app.js (custom dashboard).
     * @param {Object} checks - checks map {key: "ok"|"warn"|"fail"|"skip"}
     * @returns {{hasFail: boolean, hasWarn: boolean}}
     */
    function checksSummary(checks) {
        var hasFail = false, hasWarn = false;
        if (!checks) return { hasFail: false, hasWarn: false };
        var keys = Object.keys(checks);
        for (var i = 0; i < keys.length; i++) {
            if (checks[keys[i]] === 'fail') hasFail = true;
            else if (checks[keys[i]] === 'warn') hasWarn = true;
        }
        return { hasFail: hasFail, hasWarn: hasWarn };
    }

    /**
     * Custom status badge from the backend (optional "badge" field), for
     * services where Running/Stopped says nothing useful.
     * @param {Object} data - full API response
     * @returns {{text: string, status: string, card: string}|null}
     *   status - setStatus() state, card - card accent / dashboard chip suffix
     */
    function customBadge(data) {
        var b = data && data.badge;
        if (!b || !b.text) return null;
        var card = { ok: 'running', caution: 'caution', error: 'error', busy: 'stale' }[b.state] || 'stopped';
        return { text: String(b.text), status: card === 'running' ? 'ok' : card, card: card };
    }

    /** Packages behind a card. All the rest (Entware, base) belongs to Entware Care. */
    var SERVICE_PACKAGES = {
        'geo-split': ['geo-split', 'geo-split-data', 'aggregate6'],
        'smartdns': ['smartdns-geo-conf'],
        'smartdns-redirect': ['smartdns-redirect'],
        'sys-tune': ['sys-tune'],
        'webui': ['webui']
    };

    function _packageOwner(name) {
        for (var id in SERVICE_PACKAGES) {
            if (SERVICE_PACKAGES[id].indexOf(name) !== -1) return id;
        }
        return 'entware-care';
    }

    /** Is a package counted at a service? Entware Care, like no ID, has all of them. */
    function _countedAt(name, id) {
        return !id || id === 'entware-care' || _packageOwner(name) === id;
    }

    /**
     * Available updates of a service. Entware Care has the updates of all.
     * @param {Object} data - entware-care status response
     * @param {string} [id] - service ID, omit for all updates
     * @returns {Array<{name: string, from: string, to: string, auto: boolean}>}
     */
    function updatesFor(data, id) {
        var list = [];
        ((data && data.groups) || []).forEach(function(g) {
            (g.packages || []).forEach(function(p) {
                if (!_countedAt(p.name, id)) return;
                // A note means the version failed before: automatic updates skip it
                list.push({ name: p.name, from: p.from, to: p.to, auto: !!g.auto && !p.note });
            });
        });
        return list;
    }

    /**
     * Packages of a service (Entware Care: all) that are newer than in the stable channel.
     * @param {Object} data - entware-care status response
     * @param {string} id - service ID
     * @returns {Array<{name: string, installed: string, stable: string, action: string, needed_by: string}>}
     */
    function aheadFor(data, id) {
        return ((data && data.ahead) || []).filter(function(p) { return _countedAt(p.name, id); });
    }

    /** Explain the gray count: packages that can return to the stable version. */
    function _aheadTip(pkgs, id) {
        return [t('Newer than in Stable')].concat(pkgs.map(function(p) { return p.name + ' ' + p.installed + ', stable: ' + p.stable; }),
            pkgs.length === 1 ? t('Stays until Stable catches up') : t('They stay until Stable catches up'),
            t('To return to Stable, open {name}', { name: (getService(id) || getService('entware-care')).label })).join('\n');
    }

    /**
     * Explain the count badge: what is waiting and what happens next.
     * @param {Object} data - entware-care status response
     * @param {string} [id] - service ID, omit for all updates
     * @returns {string} multiline text
     */
    function updatesTip(data, id) {
        var pkgs = updatesFor(data, id), n = pkgs.length;
        var job = data.job || {};
        var lines = [tn(n, '{n} package update available', '{n} package updates available')];
        pkgs.slice(0, 5).forEach(function(p) { lines.push(p.name + ' ' + p.from + ' \u2192 ' + p.to); });
        if (n > 5) lines.push(t('and {n} more', { n: n - 5 }));
        if (job.state === 'running') {
            lines.push({ check: t('Checking for updates now'), rollback: t('Restoring previous versions now') }[job.step] || t('Updating now'));
        } else {
            if ((data.results || []).some(function(r) { return r.state === 'rolled_back'; })) lines.push(t('The last update failed, previous versions were restored'));
            var auto = pkgs.filter(function(p) { return p.auto; }).length;
            if (auto) {
                var when = { n: auto, date: data.auto_next };
                if (data.auto_next) lines.push(auto < n ? t('{n} of them will be installed automatically on {date}', when) : t('Will be installed automatically on {date}', when));
                else lines.push(auto < n ? t('{n} of them will be installed automatically', when) : t('Will be installed automatically'));
            }
            if (auto < n) {
                var where = { name: (getService(id) || getService('entware-care')).label };
                lines.push(auto ? t('To install the rest, open {name}', where) : t('To install, open {name}', where));
            }
        }
        return lines.join('\n');
    }

    /**
     * Red count of available updates after the text of an element, 0 removes it.
     * Without updates: gray count of packages newer than in Stable, only for
     * one service. It is not a call to action, so the total does not have it.
     * Touches the DOM only on change (the stock page has MutationObservers).
     * @param {Object} data - entware-care status response
     * @param {string} [id] - service ID, omit for all updates
     */
    function setServiceCount(el, data, id) {
        if (!el) return;
        var n = updatesFor(data, id).length, old = el.querySelector('.ew-count-anchor');
        var ahead = n || !id ? [] : aheadFor(data, id).filter(function(p) { return p.action === 'back'; });
        var tip = n ? escapeHtml(updatesTip(data, id)) : (ahead.length ? escapeHtml(_aheadTip(ahead, id)) : '');
        n = n || ahead.length;
        var html = n ? '<span class="ew-count-anchor"><span class="ew-count' + (ahead.length ? ' ew-count--ahead' : '') + '" role="img" data-ew-tip="' + tip + '" aria-label="' + tip + '">' +
            (n > 99 ? '99+' : n) + '</span></span>' : '';
        if ((el._ewCount || '') === html && !!old === !!html) return;
        el._ewCount = html;
        if (old) old.remove();
        if (html) el.insertAdjacentHTML('beforeend', html);
    }

    /**
     * Tooltip for [data-ew-tip]. Looks like [data-tooltip], but floats above
     * the page: menus and tabs scroll and would cut a CSS-only tooltip.
     */
    function _initFloatTip() {
        var tip = null, owner = null;
        function hide() {
            owner = null;
            if (tip) tip.style.visibility = 'hidden';
        }
        document.addEventListener('mouseover', function(e) {
            var el = e.target.closest ? e.target.closest('[data-ew-tip]') : null;
            if (el === owner) return;
            if (!el) { hide(); return; }
            owner = el;
            if (!tip) {
                tip = document.createElement('div');
                tip.className = 'ew-float-tip';
                document.body.appendChild(tip);
            }
            tip.textContent = el.getAttribute('data-ew-tip');
            var r = el.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight;
            var left = Math.min(Math.max(8, r.left + r.width / 2 - w / 2), window.innerWidth - w - 8);
            var top = r.bottom + 6 + h > window.innerHeight ? r.top - h - 6 : r.bottom + 6;
            tip.style.left = Math.max(8, left) + 'px';
            tip.style.top = Math.max(8, top) + 'px';
            tip.style.visibility = 'visible';
        });
        document.addEventListener('mouseleave', hide);
        document.addEventListener('click', hide, true);
        window.addEventListener('scroll', hide, true);
    }
    _initFloatTip();

    /**
     * Get inline style attribute for error/warning coloring.
     * @param {Object} e - parsed entry from parseDetails
     * @returns {string} style attribute string (includes leading space) or empty
     */
    function detailValueStyle(e) {
        if (e.isError) return ' style="color:var(--error,#f44336)"';
        if (e.isWarning) return ' style="color:var(--status-caution-text,#ffbb57)"';
        return '';
    }

    /**
     * Render detail entry value to HTML.
     * Shared logic between app.js (custom dashboard) and inject.js (stock card).
     * @param {Object} e - parsed entry from parseDetails
     * @param {Object} [opts]
     * @param {Array} [opts.dnsServerChecks] - DNS server check results for provider enrichment
     * @returns {string} value HTML
     */
    function renderDetailValue(e, opts) {
        var checks = (opts && opts.dnsServerChecks) || [];

        // Ok/Fail icons
        if (e.value === 'Ok') {
            return '<span class="ew-bool-icon ew-bool-icon--ok">\u2713</span>';
        }
        if (e.value === 'Fail') {
            return '<span class="ew-bool-icon ew-bool-icon--fail">\u2717</span>';
        }

        // Multiline entries (e.lines from parseDetails)
        if (e.lines) {
            // Interface health enrichment: add ✓/✗ for tunnel devices (mirrors DNS provider enrichment)
            var isIfaceList = IFACE_DETAIL_KEYS[e.key] === 'space-list' && e.rawValue && window._ewIfaceData;
            var rawDevs = isIfaceList ? e.rawValue.split(/\s+/).filter(Boolean) : null;
            return e.lines.map(function(l, idx) {
                var txt = l.isError ? '<span style="color:var(--error,#f44336)">' + escapeHtml(l.text) + '</span>' : escapeHtml(l.text);
                if (rawDevs) {
                    var rd = rawDevs[idx];
                    if (rd && isTunnelIface(rd)) {
                        var ifUp = _findIfaceUp(rd);
                        if (ifUp !== undefined) {
                            var ic = ifUp ? '\u2713' : '\u2717';
                            var cl = ifUp ? 'ew-bool-icon--ok' : 'ew-bool-icon--fail';
                            txt = '<span class="ew-bool-icon ' + cl + '">' + ic + '</span> ' + txt;
                        }
                    }
                }
                return txt;
            }).join('<br>');
        }

        // DNS provider enrichment
        if (/_providers?$/.test(e.key) && checks.length) {
            var provLines = e.value.split(' ').map(function(prov) {
                var chk = null;
                for (var ci = 0; ci < checks.length; ci++) {
                    if (checks[ci].provider === prov) { chk = checks[ci]; break; }
                }
                if (chk) {
                    var cIcon = chk.ok ? '\u2713' : '\u2717';
                    var cCls = chk.ok ? 'ew-bool-icon--ok' : 'ew-bool-icon--fail';
                    return '<span class="ew-bool-icon ' + cCls + '">' + cIcon + '</span> ' +
                        '<a class="ew-dns-link" href="https://' + escapeHtml(chk.host) + '" target="_blank" rel="noopener" data-tooltip="' + escapeHtml(chk.host) + '">' +
                        escapeHtml(chk.provider) + '</a>';
                }
                return escapeHtml(prov);
            });
            return '<div class="ew-dns-line">' + provLines.join('</div><div class="ew-dns-line">') + '</div>';
        }

        // Multiline splitting for addresses/ports/providers
        if (e.value.indexOf(' ') !== -1 && !e.isTimer && e.key !== 'automatic_updates' && (e.value.indexOf(':') !== -1 || /_providers?$/.test(e.key))) {
            return e.value.split(' ').map(function(s) { return escapeHtml(s); }).join('<br>');
        }

        return escapeHtml(e.value);
    }

    /**
     * Render update button HTML for an entry.
     * @param {Object} e - parsed entry with updateAction/updateTooltip
     * @returns {string} button HTML or empty string
     */
    function renderUpdateBtn(e) {
        if (!e.updateAction) return '';
        var tooltip = e.updateTooltip || t('Force Reload');
        // Background job reported by status.sh: keep spinning until it is over
        var busy = e.value === 'rebuilding...';
        return ' <button class="ew-update-btn' + (busy ? ' ew-update-btn--spinning" disabled' : '"') + ' data-action="' + e.updateAction + '" data-tooltip="' + escapeHtml(tooltip) + '">' +
            '<svg class="ndw-svg-icon svg-restart-dims" style="width:14px;height:14px;fill:currentColor"><use href="/assets/sprite/sprite.svg#restart"></use></svg></button>';
    }

    /**
     * Factory for toggle polling — fast-poll a service API after toggle until state settles.
     * @param {Object} [opts]
     * @param {number} [opts.interval] - poll interval (ms), default 500
     * @param {number} [opts.timeout] - max polling time (ms), default 10000
     * @returns {{start: Function, stop: Function, stopAll: Function, isPolling: Function}}
     */
    function createTogglePoller(opts) {
        var interval = (opts && opts.interval) || 500;
        var timeout = (opts && opts.timeout) || 10000;
        var pollers = {};

        function stop(serviceId) {
            if (pollers[serviceId]) {
                clearInterval(pollers[serviceId]);
                delete pollers[serviceId];
            }
        }

        function stopAll() {
            for (var id in pollers) {
                clearInterval(pollers[id]);
            }
            pollers = {};
        }

        /**
         * Start fast-polling for a service.
         * @param {string} serviceId
         * @param {Function} pollFn - called each tick: pollFn(svc, done). Must call done() when finished.
         */
        function start(serviceId, pollFn) {
            stop(serviceId);
            var svc = getService(serviceId);
            if (!svc) return;
            var startTime = Date.now();
            pollers[serviceId] = setInterval(function() {
                if (Date.now() - startTime > timeout) {
                    stop(serviceId);
                    return;
                }
                pollFn(svc, function() { stop(serviceId); });
            }, interval);
        }

        function isPolling(serviceId) {
            return !!pollers[serviceId];
        }

        return { start: start, stop: stop, stopAll: stopAll, isPolling: isPolling };
    }

    /**
     * Check if a Linux device name is a tunnel interface.
     * Matches prefixes: nwg, awg, wg, ovpn, l2tp, pptp, sstp, ipsec,
     * tun[0-9], tap, gre, vti, sit, ip6tnl, xfrm.
     * @param {string} dev - Linux device name
     * @returns {boolean}
     */
    function isTunnelIface(dev) {
        if (!dev) return false;
        return /^(nwg|awg|wg|ovpn|l2tp|pptp|sstp|ipsec|tun\d|tap|gre|vti|sit|ip6tnl|xfrm)/.test(dev);
    }

    /**
     * Look up interface UP state from cached interface data.
     * @param {string} dev - Linux device name
     * @returns {boolean|undefined} true=UP, false=DOWN, undefined=unknown
     */
    function _findIfaceUp(dev) {
        var data = window._ewIfaceData;
        if (!data) return undefined;
        for (var i = 0; i < data.length; i++) {
            if (data[i].name === dev) return data[i].up;
        }
        return undefined;
    }

    return {
        SERVICE_APIS: SERVICE_APIS,
        TIMER_KEYS: TIMER_KEYS,
        t: t,
        tn: tn,
        /** Translated text for HTML */
        th: function(text, vars) { return escapeHtml(t(text, vars)); },
        UPDATE_ACTIONS: UPDATE_ACTIONS,
        IFACE_SPECIAL: IFACE_SPECIAL,
        FIELD_LABELS: FIELD_LABELS,
        apiFetch: apiFetch,
        returnAfterSignIn: returnAfterSignIn,
        loadIfaceMap: loadIfaceMap,
        ifaceLabelFull: ifaceLabelFull,
        ifaceLabelShort: _ifaceLabelShort,
        escapeHtml: escapeHtml,
        getService: getService,
        hasFailField: hasFailField,
        checksSummary: checksSummary,
        customBadge: customBadge,
        updatesFor: updatesFor,
        aheadFor: aheadFor,
        packageOwner: _packageOwner,
        setServiceCount: setServiceCount,
        formatUptimeStock: formatUptimeStock,
        formatKey: formatKey,
        formatBool: formatBool,
        createPoller: createPoller,
        createTogglePoller: createTogglePoller,
        createTicker: createTicker,
        parseDetails: parseDetails,
        shortDomain: shortDomain,
        detailValueStyle: detailValueStyle,
        renderDetailValue: renderDetailValue,
        renderUpdateBtn: renderUpdateBtn,
        isTunnelIface: isTunnelIface
    };
})();
