// config-schemas.js — Config field definitions (pure data) for Entware Extras WebUI.
// Extracted from config-editor.js for maintainability.
// No dependencies. Referenced by: config-editor.js, app.js (buildUI).
"use strict";

// ── Config Schemas ───────────────────────────────────────────────────────────

/** Every hour of the day: "04:00\u201305:00" with the value "4". */
function hourOptions() {
    var list = [];
    for (var h = 0; h < 24; h++) {
        list.push({ value: String(h), label: ('0' + h).slice(-2) + ':00\u2013' + ('0' + (h + 1) % 24).slice(-2) + ':00' });
    }
    return list;
}

/**
 * Config field definitions per service (schema for form rendering).
 * always: send the value even if it is the default one.
 */
var CONFIG_SCHEMAS = {
    'geo-split': [
        { key: 'GEO_ZONE', label: 'GeoIP Zone', type: 'zone_selector',
          desc: 'GeoIP zone for subnet routing: select countries or a geopolitical union (expands to multiple countries). All 240 country zones pre-packaged.' },
        { key: 'ROUTE_IN', label: 'Source Interfaces', type: 'iface_select', hint: 'LAN/tunnel interfaces for policy rules',
          desc: 'Source LAN/tunnel interfaces for ip rule iif (space-separated). Each interface gets its own ip rule \u2192 custom route table.' },
        { key: 'ROUTE_OUT', label: 'Outgoing Interface', type: 'iface_select', multi: false, hint: 'Target outgoing interface for matched GEO traffic',
          preItems: [{ value: 'auto', label: 'Auto (ISP detect)' }],
          desc: '"auto" or empty = detect ISP automatically from default route. Explicit: "lte_br1" (ISP), "nwg0" (tunnel), "ppp0", etc.' },
        { key: 'ROUTE_GW', label: 'Gateway', type: 'radio_text', hint: 'Gateway (nexthop) for routes in geo-split tables',
          presets: [{ value: 'auto', label: 'Auto (from route)' }, { value: 'none', label: 'None (dev-only)' }],
          desc: '"auto" = detect from default route of ROUTE_OUT interface. On point-to-point interfaces (LTE/PPP) auto returns empty \u2192 routes without gateway (correct for those types).' },
        { key: 'SUBNET_LOADER', label: 'Subnet Loader', type: 'select',
          options: [{ value: 'cidr-plain', label: 'CIDR Plain' }, { value: 'ripe-json', label: 'RIPE JSON (requires jq)' }],
          hint: 'Format parser for downloaded list',
          desc: 'Available loaders: cidr-plain (default, one CIDR per line), ripe-json (RIPE stat JSON, requires jq).' },
        { key: 'SUBNET_URL', label: 'Subnet URL Override', type: 'text', hint: 'Empty = use GEO_ZONE (recommended)',
          desc: 'Override URL: if set, ignores GEO_ZONE and downloads this single URL directly. Leave empty to use GEO_ZONE (recommended).' },
        { key: 'SUBNET_AGGREGATE', label: 'Aggregate CIDRs', type: 'toggle', on: '1', off: '0', hint: 'Merge adjacent subnets \u2192 fewer routes',
          desc: 'Aggregate (merge) adjacent/overlapping CIDR subnets after download. Reduces route entries count.' },
        { key: 'DOWNLOAD_INTERFACES', label: 'Download Interfaces', type: 'iface_select', hint: 'Interfaces for subnet/zone downloads',
          preItems: [{ value: 'default', label: 'Default route' }, { value: '*', label: 'All Tunnels (*)' }],
          desc: 'Outgoing interfaces to try for downloads (in order). "default" = system default route. "*" = auto-detect all active tunnel interfaces.' },
        { key: 'DOMAINS_UPDATE_INTERVAL', label: 'Domain Update Interval', type: 'number', min: 0, hint: 'Seconds (0 = disable)',
          desc: 'Controls how often geo-split re-resolves domains and updates routes. Lower = faster reaction to CDN IP changes; higher = fewer DNS queries.' },
        { key: 'DNS_FULL_RESOLVER_PORT', label: 'DNS Resolver Port', type: 'text', hint: 'Empty = auto-detect',
          desc: 'DNS resolver port for full A-record resolution (all IPs, no speed-check). Empty = auto-detect (probe localhost:6153, then :6053, then system resolver).' },
        { key: 'MAX_CACHE_AGE', label: 'Subnet Cache TTL', type: 'number', min: 0, hint: 'Seconds (default 604800 = 7 days)',
          desc: 'Max age of cached subnet list in seconds. After expiry, subnets are re-downloaded on next start/update.' }
    ],
    'smartdns': [
        { key: 'DNS_ZONE', label: 'DNS Zone', type: 'zone_selector',
          desc: 'DNS zone preset: select countries or a geopolitical union (expands to multiple countries).' },
        { key: 'ZONE_DNS_PROVIDER', label: 'Zone DNS Provider', type: 'multi_select',
          dynamicOptions: 'zone',
          hint: 'Upstream DNS for zone group',
          desc: 'DNS provider(s) for zone/regional group. Select one or more. Resolves zone domains (ccTLDs + CDN-optimized services).' },
        { key: 'ZONE_DNS_INTERFACE', label: 'Zone Tunnel Interface', type: 'iface_select', multi: false, hint: 'Default = ISP direct',
          desc: 'Outgoing interface for zone DNS (Yandex/AdGuard). Default = ISP direct. Usually unchanged — MITM does not affect.' },
        { key: 'OTHER_DNS_PROVIDER', label: 'Other DNS Provider', type: 'multi_select',
          dynamicOptions: 'other',
          hint: 'Upstream DNS for default group',
          desc: 'DNS provider(s) for international/default group. Select one or more. Resolves all non-zone domains.' },
        { key: 'OTHER_DNS_INTERFACES', label: 'International Tunnel Interfaces', type: 'iface_select', hint: 'Default = ISP direct',
          desc: 'Outgoing interfaces for international DNS. When set, all DNS goes through tunnel only — no direct fallback (privacy by design).' },
        { key: 'DNS_TRANSPORT', label: 'DNS Transport', type: 'select',
          options: [{ value: 'auto', label: 'Auto (DoT/DoH + UDP fallback)' }, { value: 'strict', label: 'Strict (DoT/DoH only, no UDP)' }],
          hint: 'Upstream DNS encryption policy',
          desc: 'Auto: DoT/DoH preferred with UDP fallback for zone providers (Yandex, AliDNS). Strict: DoT/DoH only — all DNS queries encrypted, no plain UDP. Use Strict when DNS privacy matters (e.g., abroad with non-local ISP).' }
    ],
    'smartdns-redirect': [
        { key: 'UPSTREAM_PORT', label: 'Upstream Port', type: 'number', min: 1, max: 65535, hint: 'SmartDNS=6053, AGH=5353, Unbound=5335',
          desc: 'Port to redirect DNS traffic to (local DNS on router).' },
        { key: 'INTERFACES', label: 'Interfaces', type: 'iface_select', hint: 'LAN interfaces to intercept DNS on',
          desc: 'Interfaces to intercept (space-separated). Typical: "br0" for LAN. Add "br1" for Guest VLAN.' },
        { key: 'REDIRECT_MODE', label: 'Redirect Mode', type: 'select',
          options: [{ value: 'force', label: 'Force (intercept all DNS + block DoT)' }, { value: 'local', label: 'Local (only router-targeted DNS)' }],
          hint: 'Force = full interception | Local = permissive',
          desc: 'Force: intercepts ALL :53 DNS + blocks DoT :853. Clients cannot bypass SmartDNS. Local: intercepts only DNS to router IP. External DNS (8.8.8.8:53) and DoT (:853) pass through. For IoT devices or corporate laptops with hardcoded DNS.' },
        { key: 'WATCHDOG_SERVICE', label: 'Watchdog Service', type: 'text', hint: 'e.g. S38smartdns',
          desc: 'Restart upstream DNS service if unresponsive. Set to service name (e.g., "S38smartdns") or leave empty to disable.' },
        { key: 'PRESERVE_FILTER_PROFILES', label: 'Preserve Filter Profiles', type: 'toggle', hint: 'Not yet implemented',
          desc: 'When enabled: MACs bound via Keenetic parental-control filters are excluded from DNAT.' }
    ],
    'webui': [
        { key: 'LISTEN_PORT', label: 'Listen Port', type: 'number', min: 1, max: 65535, hint: 'Page reloads after save!',
          desc: 'Listen port for nginx-webui. Changing this will make the page reload on the new port.' },
        { key: 'INJECT_SIDEBAR', label: 'Inject Sidebar', type: 'toggle', on: '1', off: '0', hint: 'Stock Keenetic menu patch',
          desc: 'When 1: adds "Entware Extras" group with pages into the stock Keenetic sidebar. When 0: stock sidebar untouched.' },
        { key: 'DASH_POLL_INTERVAL_SEC', label: 'Poll Interval', type: 'number', min: 1, max: 86400, hint: 'Seconds (default 30)',
          desc: 'Dashboard auto-refresh polling interval in seconds. Lower = more responsive but more traffic.' },
        { key: 'NGINX_WORKERS', label: 'Nginx Workers', type: 'select',
          options: [{ value: '', label: 'Auto by RAM (<256 MB \u2192 2)' }, { value: 'auto', label: 'CPU cores' },
                    { value: '1', label: '1' }, { value: '2', label: '2' }, { value: '4', label: '4' }],
          hint: 'WebUI restarts after save',
          desc: 'Number of nginx-webui worker processes. Each worker uses ~2-3 MB RAM; status scripts run in parallel across workers. Auto: 2 workers on low-RAM routers (<256 MB), otherwise one per CPU core.' }
    ],
    'sys-tune': [
        { key: 'ZRAM_SIZE', label: 'zram Swap', type: 'select',
          options: [{ value: '', label: 'Auto (RAM/4 if <256 MB, else off)' }, { value: '0', label: 'Off' },
                    { value: '16', label: '16 MB' }, { value: '32', label: '32 MB' },
                    { value: '64', label: '64 MB' }, { value: '128', label: '128 MB' }],
          hint: 'New size applies after reboot',
          desc: 'Compressed swap in RAM. Stops thrashing and OOM kills on low-RAM routers (measured on 128 MB: sys CPU 70% \u2192 8%). Turning on/off applies immediately; a size change needs a reboot (zram cannot be resized live on Keenetic kernels).' },
        { key: 'ZRAM_ALGO', label: 'Compression', type: 'select',
          options: [{ value: 'lzo', label: 'lzo (fastest)' }, { value: 'zstd', label: 'zstd (better ratio)' }, { value: 'deflate', label: 'deflate' }],
          hint: 'Applies after reboot',
          desc: 'zram compression algorithm. lzo: lowest CPU cost (recommended for MIPS). zstd/deflate compress better but use more CPU.' }
    ],
    'entware-care': [
        { key: 'UPDATE_CHANNEL', label: 'Update Channel', type: 'select', always: true,
          options: [{ value: 'stable', label: 'Stable (recommended)' }, { value: 'dev', label: 'Dev (latest builds)' }],
          hint: 'For Keenetic Extras packages only',
          desc: 'Dev gets new versions first, Stable gets them after testing. When you change from Dev to Stable, the installed versions stay until Stable catches up. To return to the stable versions at once, use the button on the card.' },
        { key: 'UPDATE_HOUR', label: 'Update Time', type: 'select',
          options: hourOptions(),
          hint: 'Router local time',
          desc: 'When the router checks for updates (every day) and installs those chosen in Install Automatically. The exact minute is random. Internet and DNS may drop for a minute.' },
        { key: 'AUTO_EVERY_DAYS', label: 'Install Updates', type: 'select',
          options: [{ value: '1', label: 'Every day' }, { value: '7', label: 'Every week' }, { value: '30', label: 'Every month' }],
          hint: 'For automatic installation only',
          desc: 'How often updates are installed automatically. New versions are checked for every day anyway, and you can install them at any time yourself. If an installation fails, it is tried again the next night.' },
        { key: 'AUTO_GROUPS', label: 'Install Automatically', type: 'select',
          options: [{ value: '', label: 'Nothing, only check' }, { value: 'kee', label: 'Keenetic Extras only' }, { value: 'kee entware', label: 'Keenetic Extras and Entware' },
                    { value: 'kee entware core', label: 'Everything, with Entware core',
                      danger: 'If an update of Entware core breaks, rollback may not work and Entware has to be reinstalled. Not recommended for a router you cannot reach in person.' }],
          hint: 'New versions are checked for every day. What is not chosen here, you update manually',
          desc: 'Only check: the red counts show new versions, and you install them with the Update button. Entware core is libc, busybox and opkg: all other Entware packages depend on them. If their update breaks, the previous versions may not be restored and Entware has to be reinstalled. The router itself keeps working.' }
    ]
};

/** Services with nothing to restart: the button says just "Save". */
var CONFIG_NO_RESTART = ['entware-care'];

/** Labels for modal title per service. */
var CONFIG_LABELS = {
    'geo-split': 'Geo-Split',
    'smartdns': 'SmartDNS Geo-Config',
    'smartdns-redirect': 'DNS Redirect',
    'webui': 'WebUI',
    'sys-tune': 'System Tune',
    'entware-care': 'Entware Care'
};
