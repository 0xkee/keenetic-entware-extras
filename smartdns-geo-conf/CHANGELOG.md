# Changelog

All notable changes to `smartdns-geo-conf` are documented here.

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [0.16.0] - 2026-12-25

### Added
- **`CACHE_SIZE`** config option (`defaults.conf`) — `""` = auto by RAM: <256 MB → `cache-size 4096`, otherwise template value (20000). Explicit number overrides. Applied by `S37smartdns-conf` to the active `smartdns.conf` on start/restart/enable (split template untouched)

### Fixed
- **OOM on 128 MB routers** — on KN-2310 with KeeneticOS 5.2 the kernel OOM-killer repeatedly killed smartdns (29 kills in ~1.7 h). Smaller cache on low-RAM devices reduces smartdns RSS growth by ~8-12 MB

### Dependencies
- Requires `keenetic-entware-extras (>= 0.21.0)` (`mem_total_mb`)

## [0.15.1] - 2026-09-27

### Fixed
- **Tunnel health check: skip pseudo-values** — `"default"` and `"*"` in OTHER_DNS_INTERFACES/ZONE_DNS_INTERFACE caused false `warn`/`fail` (no `/sys/class/net/default/operstate`). Both `check_iface_health()` (JSON) and text output tunnel marks now skip WebUI pseudo-values. Fixes yellow card on dashboard when "Default route" is selected alongside real tunnel interfaces.

## [0.15.0] - 2026-09-27

### Added
- **Tunnel interface health indicators** — `status.sh` checks operstate of configured tunnel interfaces (OTHER_DNS_INTERFACES + ZONE_DNS_INTERFACE) via sysfs. CLI shows per-interface ✓/✗ marks. JSON adds `checks.iface_health` ("ok"/"warn"/"fail"/"skip") and `details.zone_interface` when ZONE_DNS_INTERFACE is set. All DOWN → fail (STATUS_OK=1), partial DOWN → warn, all UP → ok.

## [0.14.4] - 2026-08-30

### Fixed
- Add missing `bind-dig` to package dependencies — `dns-check.sh` requires `dig` at runtime

## [0.14.3] - 2026-08-28

### Changed
- Docs: installation instructions updated for opkg feed — `opkg install smartdns-geo-conf` instead of `.ipk` filenames, opkg repo setup steps in user manual

## [0.14.2] - 2026-08-16

### Changed
- README: document `DNS_TRANSPORT` parameter in Zone configuration section
- User manual (RU): add `DNS_TRANSPORT` section with `auto`/`strict` mode descriptions

## [0.14.1] - 2026-07-30

### Changed
- `status.sh`: colored status marks and bold section headers via `lib/status.sh` color system; `--color`/`--no-color` flag support
- `status.sh`: `dns_test()` migrated from raw `_text_buf` printf to `status_line()` API — consistent format with all other status lines

## [0.14.0] - 2026-07-30

### Added
- **`DNS_TRANSPORT` config parameter** — upstream DNS encryption policy: `auto`
  (default, current behavior — DoT/DoH + UDP fallback) or `strict` (DoT/DoH only,
  no plain UDP). Use `strict` when DNS privacy matters (e.g., abroad with non-local ISP).

### Removed
- **`SMARTDNS_PORT` removed from WebUI** config editor. Parameter remains in
  `defaults.conf` and scripts (auto-detect via `/proc/net/tcp` works reliably).

## [0.13.0] - 2026-07-29

### Changed
- **Tunnel interfaces imply no direct fallback**: when `OTHER_DNS_INTERFACES` is
  set, only tunnel-bound upstream servers are generated — no direct (non-tunnel)
  fallback. Setting tunnel interfaces IS the privacy policy now.
- `ZONE_DNS_INTERFACE` behavior unchanged — zone providers always use the
  configured interface (UDP fallback included), as before.

## [0.12.1] - 2026-07-29

### Fixed
- **`status.sh` upstream provider checks: probe through SmartDNS instead of direct dig**.
  Previous approach tested providers via `dig @IP` on default route — produced false negatives
  when providers are reached through tunnel interfaces (`OTHER_DNS_INTERFACES`, `ZONE_DNS_INTERFACE`).
  Now derives provider health from DNS test results (resolution through SmartDNS port),
  which tests the actual path SmartDNS uses regardless of tunnels or direct routing.
  Eliminates flickering on 4G/LTE setups and removes ~7 dig fork calls from status poll.

## [0.12.0] - 2026-07-29

### Added
- **`dns-check.sh` DNS source indicator**: new JSON fields `dns_source` (`"system"` or
  `"smartdns"`) and `dns_port` — consumers can distinguish system resolver fallback
  from SmartDNS zone routing. Text output shows `⚠ SmartDNS not running` warning.

## [0.11.5] - 2026-07-29

### Fixed
- **`dns-check.sh` works when SmartDNS is disabled**: checks `/proc/net/tcp` before
  using `SMARTDNS_PORT` — falls back to system resolver `:53` when SmartDNS is stopped.
  `SMARTDNS_PORT=0` or empty → full auto-detect via `detect_dns_port(main)`.
- **`status.sh` works with `SMARTDNS_PORT=0`**: auto-detects actual listening port
  via `detect_dns_port(main)` → fallback `6053` when SmartDNS not running (disabled mode
  already skips DNS tests).
- **`status.sh` DNS tests false-positive on connection refused**: Entware `dig +short`
  outputs `";; communications error..."` to stdout (not stderr); `2>/dev/null` didn't
  catch it. Added `grep -v '^;;'` filter + `is_ipv4` validation for the result.
  Applies to both text (`dns_test()`) and JSON (`collect_dns_tests_json()`) output paths.
- **`status.sh` DNS tests skip when process not running**: `show_dns_tests()` and
  `collect_dns_tests_json()` now early-exit when `_st_running=false` instead of
  sending 6 doomed `dig` queries (~12s timeout waste) with misleading results.

### Added
- **`SMARTDNS_PORT=0` = auto-detect**: new sentinel value — `0` or empty in `config.conf`
  triggers `/proc/net/tcp` auto-detection. WebUI field updated with `0 = auto-detect` hint.
  Default changed from `SMARTDNS_PORT=6053` to `SMARTDNS_PORT=0` (auto-detect).

### Changed
- **`status.sh`**: sources `lib/ip.sh` (adds `detect_dns_port()` for auto-detect).

- **`dns-check.sh`: `"verified"` field** — direct UDP probe to first upstream of
  the expected DNS group (e.g. Yandex `77.88.8.8` for zone-group, Google `8.8.8.8`
  for other); compares with SmartDNS answer. `true` = routing confirmed; `false` =
  mismatch detected; `null` = probe unavailable. Text output: `Verified: ✓/✗`.
  JSON: top-level `"verified"` boolean/null field.
- **`get_probe_ip()`** helper in `dns-check.sh` — returns first non-system upstream
  IP for a DNS group (skips `system` provider; used for probe verification).

### Changed
- **`lib/ip.sh`: `detect_dns_port()` rewritten** — replaces slow `dig`-based probing
  (3×1s worst-case timeout) with instant `/proc/net/tcp` check. New optional arg
  `"main"` skips port 6153 (used by `dns-check.sh` which queries SmartDNS main port).

### Documentation
- `docs/user-manual.ru.md`: corrected `disable` semantics — it is a **full shutdown**
  (SmartDNS + smartdns-redirect stop, DNS reverts to Keenetic system), not a "default
  forwarder" mode. The "default" mode row removed from the modes table.
- `README.md`: same fix — `disable` comment updated to "full shutdown — DNS reverts to
  Keenetic system/ndnproxy".
- `docs/dns-landscape-research.md` moved to `docs/archive/` — contains outdated/harmful
  recommendations (`force-qtype-SOA 65` removed in v0.11.3; `restart-on-crash yes` known
  broken as BUG-6). Historical reference only.

## [0.11.3] — 2026-07-28

### Fixed
- **ECH (Encrypted Client Hello) support**: removed `force-qtype-SOA 65` directive
  that blocked HTTPS/SVCB DNS records (type 65). Browsers can now receive ECH
  parameters from upstream DNS servers (Cloudflare, Google) and encrypt SNI in
  TLS ClientHello. No impact on geo-split (uses A-records only).

### Removed
- `config/smartdns-default.conf` — dead code; `disable` action fully stops the
  SmartDNS daemon (`S38.disabled`) and never activated this config. Also removed
  `CONF_DEFAULT` variable from `config/defaults.conf` and deploy block from
  `packaging/postinst`.

## [0.11.2] — 2026-07-28

### Changed
- `scripts/status.sh`: deduplicate `show_ports()` — delegate to `status_show_port()`
  from `lib/status.sh` instead of inline loop (no functional change)
- `config/defaults.conf`: expanded PIDFILE comment (upstream daemon path clarification)

## [0.11.1] — 2026-07-27

### Fixed
- **`status.sh --json` disabled state**: runtime values (uptime, pid, memory, ports)
  now reset to empty/zero when service is disabled — prevents phantom uptime from
  stale pidfile
- **`status.sh --json` dns_tests when disabled**: skip DNS dig tests when service is
  disabled — prevents raw dig error strings (`;; communications error...`) in JSON
- **`status.sh --json` checks when disabled**: runtime checks (`process`, `ports`)
  now return `"skip"` instead of `"fail"` when disabled — prevents false caution
  state in webui
- **`status.sh --json` disabled marker**: added `disabled: true` detail field when
  service is fully disabled

## [0.11.0] — 2026-07-27

### Added
- **Disable = full shutdown**: `S37smartdns-conf disable` now fully stops SmartDNS
  (renames S38 init script) and stops smartdns-redirect. DNS reverts to system
  (ndnproxy). `enable` restores everything.
- `S37smartdns-conf`: `do_restore_s38()`, `do_disable_s38()`, `do_stop_redirect()`,
  `do_start_redirect()` — service lifecycle helpers

### Fixed
- **Zone UDP fallback missing `-interface`**: when `ZONE_DNS_INTERFACE` is set,
  UDP fallback servers now also get `-interface` binding. Previously plain UDP
  went through ISP directly — potential privacy leak.

### Changed
- `S37smartdns-conf start`: when disabled, renames S38 to prevent boot auto-start
  (S37 runs before S38 in rc.unslung boot sequence)
- `S37smartdns-conf disable`: no longer switches to "default forwarder" mode —
  performs full shutdown instead
- `do_activate()`: simplified — always copies split config (default mode removed)

## [0.10.14] — 2026-07-27

### Fixed
- `S37smartdns-conf`: `do_bind_addrs()` — IPv6 bind order: LAN address first,
  loopback last (mirrors IPv4 order for consistent port listing in status)

## [0.10.13] — 2026-07-27

### Added
- `S37smartdns-conf`: `do_bind_addrs()` — regenerates `bind-addrs.conf` (IPv4 +
  IPv6) on every start/restart/enable/disable. Auto-detects global IPv6 on br0
  and adds IPv6 bind directives for SmartDNS — enables `smartdns-redirect`
  IPv6 DNAT mode

### Changed
- `postinst`: removed inline `bind-addrs.conf` generation — now handled by
  S37 `do_bind_addrs()` on restart (called from postinst step 6)

## [0.10.12] — 2026-07-21

### Fixed
- **opkg install conflict with upstream smartdns**: removed `/opt/etc/smartdns/smartdns.conf`,
  `smartdns-split-dns.conf`, `smartdns-default.conf` from `data.tar.gz` — these files are
  already deployed by `postinst` + S37 init script. Fixes `check_data_file_clashes` error
  on clean installs where upstream `smartdns` conffiles claims `/opt/etc/smartdns/smartdns.conf`.
  (reported by nikolay1980)

## [0.10.11] — 2026-07-12

### Changed
- Status: `zone_dns_provider` → `zone_dns_providers`, `other_dns_provider` → `other_dns_providers`

### Added
- Init `flush-cache`: stop SmartDNS, delete persistent cache, restart

## [0.10.10] — 2026-07-12

### Changed
- `status.sh`: `custom_providers` field hidden in JSON when 0 — avoids false-red
  display in WebUI (0 custom providers is normal, not an error)

## [0.10.9] — 2026-07-12

### Added
- `status.sh`: custom DNS providers count — `Config` line now shows
  `(N servers, M rules, K custom)` when `dns-providers-custom.conf` exists.
  JSON: `custom_providers` numeric field.

## [0.10.8] — 2026-07-11

### Fixed
- **DoH `-host-ip` now optional**: custom DoH providers (Private AdGuard DNS,
  NextDNS, etc.) can omit `IP1`/`IP2` — SmartDNS will resolve hostname via
  bootstrap/UDP instead of IP pinning. Previously, `-host-ip` was always emitted
  in `generate-conf.sh`, which broke profile identification for personal DoH
  services that rely on anycast/CDN hostname routing.

### Changed
- `_emit_doh_server()` / `_emit_zone_doh()` in `generate-conf.sh`: switched from
  heredoc to printf-based output for conditional `-host-ip` support
- postinst template: added Private DoH (AdGuard/NextDNS) example with empty IP
- Documentation: updated DoH examples in user-manual.ru.md and README.md

## [0.10.7] — 2026-07-02

### Added
- `dns-check.sh --json`: new `"groups"` array in JSON output — always lists
  BOTH DNS groups ("zone" and "other"/default) with their configured
  providers/servers/interface and a `matched` flag, regardless of which
  group actually resolved the queried domain. Enables the WebUI DNS Check
  diagram to always show all configured DNS paths (mirrors geo-split
  route-check's `all_paths` behavior). Legacy `zone`/`upstream` fields
  (matched-group-only) are unchanged for backward compatibility. Text
  (non-`--json`) CLI output is unchanged — stays concise, matched group only.

## [0.10.6] — 2026-06-29

### Added
- `dns-check.sh`: diagnostic tool — shows DNS zone, upstream, resolved IPs for WebUI

## [0.10.5] — 2026-06-17

### Fixed
- **DNS probe timeout**: increased from 2s to 3s (`+time=3`) in both
  `collect_dns_tests_json()` and `collect_dns_server_checks_json()`. Reduces
  false-positive ✗ indicators when upstream DNS (DoT/DoH via tunnel) is momentarily
  slow. Early-exit logic (skip after 2 fails) limits worst-case impact.

## [0.10.4] — 2026-06-16

### Added
- **Custom DNS providers** (`dns-providers-custom.conf`) — user-defined DNS servers
  preserved across package upgrades. Supports UDP, DoT, DoH protocols. Template with
  examples created on first install by postinst. Custom providers appear in WebUI
  dropdown alongside built-in catalog.

## [0.10.3] — 2026-06-15

### Fixed
- **CPU-safe DNS checks for degraded networks**: reduced dig timeout from 3s to
  2s for local SmartDNS queries, added `+tries=1` everywhere. Added early-exit
  logic: if 2+ DNS tests fail (timeout), remaining tests are skipped with
  "SKIPPED" result instead of blocking CPU for 3s×N. Prevents cascade CPU
  overload on routers with filtered/slow uplinks (e.g., middlebox filtering).
- `collect_dns_server_checks_json()`: same early-exit for upstream reachability
  checks — if 2+ upstreams timeout, skip remaining (network is clearly down).

## [0.10.2] — 2026-06-15

### Changed
- `scripts/status.sh`: refactored text output to use declarative accumulator API
  (`status_line`, `status_section`, `status_emit_text`). Added `text_output()`
  function parallel to `json_output()`. No visual output change.

## [0.10.1] — 2026-06-15

### Changed
- `scripts/status.sh`: refactored `json_output()` to use declarative
  `status_detail`/`status_check_result`/`status_emit_json` API from lib/status.sh.
  No change to JSON output format.

## [0.10.0] — 2026-06-15

### Changed
- `default` DNS provider renamed → `system`. More accurate: resolves from
  Keenetic system DNS config (`/tmp/ndnproxymain.conf`), not necessarily ISP-assigned.
  Update `config.conf` if you used `OTHER_DNS_PROVIDER="default"` or `ZONE_DNS_PROVIDER="default"`.
- `dns-providers.conf`: added `*_LABEL` variables for each provider (used by WebUI dynamic list)

## [0.9.0] — 2026-06-15

### Added
- **`system` (Keenetic DNS) provider** — provider option for both `OTHER_DNS_PROVIDER` and
  `ZONE_DNS_PROVIDER`. Uses plain UDP to system DNS servers (read dynamically from
  `/tmp/ndnproxymain.conf` at config generation time). Lowest latency, no encryption overhead.
- `_get_isp_dns_ips()` helper in `generate-conf.sh` — parses ISP nameservers from
  `/tmp/ndnproxymain.conf` (filters out SmartDNS :6053 and loopback)
- New protocol type `udp` in provider catalog (`dns-providers.conf`)

## [0.8.0] — 2026-06-09

### Changed
- **Dynamic DNS zone generation** — replaced 235 static zone files (`config/zones/*.conf`)
  with runtime generation from `dns-providers.conf` + `zone-routing-rules.conf`
- **Configurable DNS providers** — new `OTHER_DNS_PROVIDER` and `ZONE_DNS_PROVIDER`
  settings in config. Supports: google, cloudflare, quad9, mullvad, controld, adguard (international);
  yandex, adguard, alidns, tencent (regional/zone)
- `generate-conf.sh` fully rewritten — dynamic provider lookup, zone routing from rules file
- `status.sh` — shows Zone DNS / Other DNS providers in text and JSON output

### Added
- `config/dns-providers.conf` — catalog of 15 DNS providers with IPs, hostnames, protocols
- `config/zone-routing-rules.conf` — IDN TLDs (30 countries) + extra CDN domains (80+ countries)
- `OTHER_DNS_PROVIDER` / `ZONE_DNS_PROVIDER` config options (space-separated provider names)
- **DNS Server Checks** — `status.sh --json` now includes `dns_server_checks` array:
  direct reachability test for each configured upstream provider (dig @IP, TTL=15s cache)

### Removed
- `config/zones/` directory (235 static zone files — replaced by dynamic generation)
- `scripts/generate-zone-presets.sh` (dev-time zone generator, no longer needed)
- `scripts/patch-zone-labels.py` (emoji label patcher, no longer needed)

## [0.7.1] - 2026-06-07

### Changed
- Migrated unions data from `config/unions.conf` to shared `lib/geo.sh`
- `generate-conf.sh`: uses `resolve_geo_zone()` from lib/geo.sh
- `status.sh`: uses `resolve_geo_zone()` from lib/geo.sh
- Removed `config/unions.conf` (all data now in shared library)

## [0.7.0] - 2026-06-07

### Added
- 234 zone preset configs in `config/zones/` (was 5 EAEU only)
- Full ISO 3166-1 alpha-2 coverage: every country in any union now activates
- China zone: AliDNS + Tencent DNSPod (mainland-optimized)
- CIS zones: Yandex + AdGuard (regional CDN presence)
- Default zones: Cloudflare + Google DoT (global anycast)
- `scripts/generate-zone-presets.sh` — regenerate all zone presets

### Changed
- Unions now fully operational — no more "no zone preset" warnings

## [0.6.0] - 2026-06-07

### Changed
- **Package renamed**: `smartdns-conf-ru-split` → `smartdns-geo-conf`
- Directory: `smartdns-conf-ru-split/` → `smartdns-geo-conf/`
- Git tag prefix: `smartdns-conf-v` → `smartdns-geo-conf-v`
- LOG_TAG updated to `smartdns-geo-conf`

### Migration
- Users must `opkg remove smartdns-conf-ru-split` then `opkg install smartdns-geo-conf`
- Config file path changed: `/opt/keenetic-entware-extras/smartdns-geo-conf/config/config.conf`

## [0.5.1] - 2026-06-07

### Changed
- generate-conf.sh: skip "default" pseudo-value in interface lists (WebUI sends "default" for default route)

## [0.5.0] - 2026-06-06

### Added
- **Multi-zone DNS routing** — configurable `DNS_ZONE` in `config/config.conf`:
  single country (`ru`, `by`, `kz`, `am`, `kg`) or union (`eas`, `cis`, `brics`, etc.)
- **Tunnel interface binding** for international DNS (`OTHER_DNS_INTERFACES`) and
  zone DNS (`ZONE_DNS_INTERFACE`) — MITM protection
- `config/config.conf` — user configuration file (preserved on opkg upgrade)
- `config/unions.conf` — 35+ geo-political unions reference (EAEU, CIS, BRICS,
  NATO, EU, Schengen, ASEAN, GCC, etc.)
- `config/zones/{ru,by,kz,am,kg}.conf` — static per-country DNS server presets
  with nameserver routing rules and CDN-optimized services
- `scripts/generate-conf.sh` — generates `dns-servers-other.conf` and
  `dns-zones-active.conf` from config.conf settings
- `init.d/S37smartdns-conf` — init script: generates configs at start,
  supports enable/disable/status commands

### Changed
- `smartdns.conf` — hardcoded DNS servers and zones replaced with
  `conf-file` includes (generated dynamically)
- `smartdns-default.conf` — uses generated `dns-servers-other.conf`
- `toggle.sh` — deprecated; thin wrapper over S37smartdns-conf
- `postinst` — installs S37 init script, calls generate-conf.sh

### Packaging
- Version bump: 0.4.4 → 0.5.0
- Added `conffiles`: config.conf preserved on upgrade
- Updated `prerm`/`postrm`: cleanup S37 + generated config snippets

## [0.4.4] - 2026-06-01

### Changed
- `status.sh`: status word (`✓ Alive` / `✗ Fail`) printed on title line

### Fixed
- `smartdns.conf` — misleading comment about leading dot in nameserver rules;
  clarified that `/.ru/ru` and `/ru/ru` are equivalent (suffix match)

## [0.4.3] - 2026-05-16

### Added
- TCP listeners (`bind-tcp`) on ports 6053 and 6153 — fixes TCP DNS timeout
  when `smartdns-redirect` forwards TCP traffic to SmartDNS

## [0.4.2] - 2026-05-12

### Fixed
- Toggle script state persistence across reboots

### Changed
- Default DNS config uses DoH for international resolvers
