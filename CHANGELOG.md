# Changelog

All notable changes to `keenetic-entware-extras` (base package) are documented here.<!--  -->

Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/)
Versioning: [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)

## [Unreleased]

### Added
- `scripts/install.sh`: address of the web UI at the end, if `webui` is installed
- `scripts/install.sh`: a failed download is tried once more, the reason of a failure is on the line with ❌
- `scripts/install.sh`: the menu items A, F and U show how many packages they install, reinstall or remove, as P and S already did. The items P, A, F and U say "Extras packages": Entware system packages are updated only by S
- `scripts/install.sh`: after a change of the channel, `entware-care` (if installed) refreshes its list of updates

### Fixed
- `scripts/install.sh`: does not start while `entware-care` is working: its rollback would undo the changes
- Manual setup in the docs: the `aggr6` repository address had no architecture (404), and the channel commands missed it

## [0.24.0] - 2026-12-26

### Added
- New package **`entware-care`** registered in `build-ipk.sh`, `deploy.sh`, `install.sh` catalog, `release.yml`, `Makefile`, `bug-report.sh`
- `scripts/install.sh`: `--upgrade` flag — updates only the installed packages, without the menu (same as `P`). Can be combined with `--upgrade-system`

### Changed
- `scripts/install.sh`: exit code is 1 if a package failed to install or be removed; with command-line arguments also if a package is unknown or not in the channel. It used to be 0
- `scripts/install.sh`: the menu hint names the right key — `P` for updates, `A` only when there are packages to install. `P` comes first, `A` is hidden when nothing is left to install, and "Everything available is installed and up to date" is shown when there is nothing to do
- `scripts/install.sh`: `F` without numbers reinstalls only installed packages; it used to install the missing ones too. `--force --all` still covers all packages
- `scripts/install.sh`: `A` also updates hidden dependencies (`geo-split-data`, `aggregate6`)

### Fixed
- `lib/common.sh`: `json_escape_val` did not escape quotes and backslashes under BusyBox awk (on every router), so a value with a quote broke the whole JSON
- `lib/common.sh`: status pages no longer call `opkg` to read package versions. `opkg` allows one copy at a time, so versions disappeared while something was being installed, and an open page could make an installation fail
- `scripts/install.sh`: uninstall left `aggregate6` on the router
- `scripts/install.sh`: uninstall reported "removed" even when `opkg remove` failed
- `scripts/install.sh`: `U` in the menu removed everything without asking — it now lists the packages and asks for confirmation. The `--uninstall` flag still does not ask
- `scripts/install.sh`: Enter or a typo in the channel prompt switched to `stable` — the current channel is now kept

## [0.23.0] - 2026-12-26

### Added
- `scripts/install.sh`: several menu options at once, e.g. `s p 7`, done in the order entered, without duplicates. The same applies to command-line arguments. `f` with numbers force-reinstalls only those packages. `c`, `u` and `q` work only on their own

### Changed
- `scripts/install.sh`: packages that are not in the current channel are hidden in the menu unless installed, and `A` / `F` skip them
- `scripts/install.sh`: an invalid answer shows the menu again instead of exiting

## [0.22.1] - 2026-12-26

### Fixed
- `scripts/install.sh`: "Unknown package" after the fallback download (when `opkg update` fails) — indices were saved unpacked, but opkg reads only gzipped ones, so it saw no packages at all. Broken indices from earlier runs are downloaded again
- `scripts/install.sh`: packages missing from the current channel (e.g. `sys-tune` in `stable`) ended with "install failed" — the menu now shows `not in stable`, and installation skips them with an explanation
- `scripts/install.sh`: feed versions were empty in the menu with gzipped package indices (what `opkg update` saves)
- `scripts/install.sh`: `--stable` / `--dev` kept using the old channel's package index for up to 10 minutes after switching

## [0.22.0] - 2026-12-26

### Added
- `scripts/install.sh`: upgrade of Entware system packages — menu item `S` (lists versions and free space, asks for confirmation) and the `--upgrade-system` flag (no confirmation). Replaces the "run `opkg upgrade`" hint. Checks that the Entware repository is reachable first. Afterwards restarts webui and SmartDNS if nginx or smartdns were upgraded, and keeps the stock `S80nginx` disabled (the upgrade makes it executable again, and it would take port 80 at boot)
- `sys-tune` added to `README.md`, `user-manual.ru.md` and `releases/README.md`
- RAM requirements in `README.md` and `user-manual.ru.md`: 128 MB supported, 256 MB recommended

### Fixed
- `scripts/install.sh`: package names as arguments (`sh -s -- geo-split webui`) were skipped as "Unknown option" — only menu numbers worked

## [0.21.1] - 2026-12-25

### Changed
- `lib/zones.sh` → `lib/zones.txt` — it is a data file (country labels), never sourced as shell. Names with `(` / `&` broke `make lint` (shellcheck SC1036). Readers updated: webui 0.41.1, net-check 0.2.16

## [0.21.0] - 2026-12-25

### Added
- `lib/common.sh`: `mem_total_mb()` — total RAM in MB from `/proc/meminfo` (0 if unavailable). Used for low-RAM tuning on 128 MB routers
- `lib/common.sh`: `fw_version()` — firmware title (e.g. `5.2`) cached per boot in `/tmp/kee-fw-version` (keyed by kernel `boot_id`). Avoids spawning `ndmc` (~3 MB RSS, loads ndm) on every status poll
- `lib/common.sh`: `json_escape_var()` — JSON escaping into `$_je` without forks for clean values (fallback to `json_escape_val` for `\`, `"`, tab, newline)
- New package **`sys-tune`** registered in `build-ipk.sh`, `deploy.sh`, `install.sh` catalog, `Makefile`, `bug-report.sh`
- `scripts/profile-ui.sh <host> [runs]` — dev tool: forks / wall time / CPU per WebUI status endpoint + memory snapshot

### Changed
- `lib/status.sh`: `status_detail()` and `status_check_result()` build JSON in place — no `$(...)` subshells / `printf | awk` per field (previously ~4 processes per detail). All packages' `status.sh --json` benefit; measured fork-bound on 128 MB routers (~770 forks per dashboard poll)

## [0.20.0] - 2026-11-05

### Fixed
- `scripts/install.sh`: `geo-split-data` and other hidden kee dependencies not upgraded — `install_pkg()` now uses `opkg upgrade` for already-installed packages (upgrades dependencies too); `upgradable_pkgs()` tracks hidden kee packages (`geo-split-data`, `aggregate6`) for upgrade detection

### Added
- `scripts/install.sh`: hidden dependency upgrade display — shows `geo-split-data`, `aggregate6` upgrade info below the package table when updates available
- `scripts/install.sh`: Entware system package upgrade hint — counts non-kee upgradable packages and shows `opkg upgrade` recommendation in the menu

## [0.19.2] - 2026-10-28

### Fixed
- `scripts/install.sh`: `P) Upgrade` silently exits without upgrading — `upgradable_pkgs()` returns non-zero exit code when last catalog package is not upgradable, triggering `set -e` script termination; added explicit `return 0`

## [0.19.1] - 2026-10-28

### Fixed
- `scripts/install.sh`: false `❌ install failed` on non-fatal opkg errors (e.g. `remove_obsolesced_files` for already-deleted files) — now detects `Configuring <pkg>` as success signal, shows `⚠️ installed with warnings` instead
- `scripts/install.sh`: `P) Upgrade` was upgrading all system packages — now filtered to catalog packages only

## [0.19.0] - 2026-10-28

### Added
- `scripts/install.sh`: package version & status display in interactive menu — shows feed version, installed version, upgrade arrows (`🔄 0.18.0 → 0.19.1`), new package indicator (`· 0.6.5 new`), and summary hint (`💡 2 update(s), 1 new`)
- `scripts/install.sh`: `P) Upgrade N package(s)` menu option — one-key upgrade for all outdated packages (shown conditionally when updates available)
- `scripts/install.sh`: batch-optimized version caching — 2 opkg calls + 1 file parse instead of 13 individual opkg calls; loading indicator

### Changed
- `scripts/install.sh`: `show_summary()` — conditional counters, only non-zero stats shown (was: always showing `❌ 0 failed`)

## [0.18.2] - 2026-09-27

### Added
- `lib/ip.sh`: `iface_is_up()` — sysfs operstate check for tunnel interface health (instant, ~1ms, no network I/O)

## [0.18.1] - 2026-09-08

### Changed
- `lib/ip.sh`: `list_aggregate_cidrs()` uses `aggregate6` instead of ISC `aggregate`
- `install.sh`: adds second opkg feed `aggr6` for aggregate6 dependency

## [0.18.0] - 2026-08-29

### Added
- `scripts/install.sh` — `--uninstall` mode: removes all kee packages (reverse order) and opkg feed; interactive `U) Uninstall all packages` menu option

### Changed
- `README.md` — rewritten: removed Project structure / Development / Subprojects sections; added per-package descriptions (accessible + technical); added Uninstall section with one-liner

## [0.17.0] - 2026-08-28

### Added
- `scripts/install.sh` — `--stable`/`--dev` CLI flags for channel selection; interactive `C) Change channel` option in package menu with `📡 Channel:` indicator; auto-detect existing channel from opkg.conf; default to `stable` for first-time install
- `scripts/install.sh` — `upgraded` status label and `🔄 N upgraded` counter in summary (was: upgrades shown as "installed")
- CI: `auto-tag.yml` — auto-creates git tags when `packaging/*/control` version changes on push to master, dispatches `release.yml` for each changed package
- CI: `release.yml` — supports `workflow_dispatch` with `tag` input (for auto-tag triggering)

### Fixed
- `scripts/install.sh` — `update_index()` skipped `opkg update` after channel switch (index file was "fresh" from previous channel)
- `scripts/generate-packages-index.sh` — non-standard shebang `#!/bin/bash` → `#!/opt/bin/sh`, removed `pipefail` bashism

## [0.16.19] - 2026-08-28

### Changed
- Docs: installation instructions updated for opkg feed (`opkg install <pkg>` instead of `.ipk` filenames)
- `releases/README.md`: opkg repo docs overhaul — channels table, feed name `kee`, switch/install/uninstall sections
- `user-manual.ru.md`: installation section rewritten for opkg feed (was `.ipk` filenames)
- `scripts/install.sh`: minor UI fixes (menu spacing, emoji alignment in summary)

## [0.16.18] - 2026-08-28

### Fixed
- `scripts/install.sh` — crash when running via `ssh host "curl ... | sh"` (no TTY): `/dev/tty` exists but not functional without `-t` flag, now properly detected with subshell open test
- `scripts/install.sh` — prompt text leaked into `$choice` variable (printf to stdout captured by `$()` subshell), now outputs prompt to stderr
- `scripts/install.sh` — menu descriptions misaligned (manual spacing), now uses `printf %-26s` for consistent column layout
- `scripts/install.sh` — "up to date" packages were force-reinstalled unconditionally ("migrating to feed"), now correctly skipped

### Changed
- `scripts/install.sh` — refactored package catalog from 12 individual variables + case-based lookup to single `CATALOG` string with loop-based `pkg_name()`/`pkg_desc()` helpers
- `scripts/install.sh` — `indent()` changed from `sed` to `while read` loop for line-buffered (real-time) output streaming over SSH
- `scripts/install.sh` — validate user input in `parse_choice()`: reject non-numeric tokens before catalog lookup
- `scripts/install.sh` — show menu with available packages even when no TTY, then die with usage hint
- `scripts/install.sh` — interactive menu: added `F)` option for force reinstall of all packages (explicit `--force` for CLI)

### Added
- `scripts/install.sh` — bootstrap installer (`curl | sh`): auto-installs wget-ssl, configures opkg feed, interactive package menu, `--force` reinstall, `--all` mode, deploy.sh-style emoji output with summary
- `scripts/generate-packages-index.sh` — opkg Packages index generator for self-hosted repo (dev script, not shipped in .ipk)
- CI: `release.yml` auto-deploys .ipk to `dev/` channel on gh-pages after GitHub Release
- CI: `promote.yml` workflow for manual dev→stable promotion
- opkg repo: `gh-pages` orphan branch with `dev/` and `stable/` channels (7 packages, Packages + Packages.gz indexes)

## [0.16.17] - 2026-08-22

### Added
- `lib/privacy.sh` — shared privacy filter: `priv_mask_ip_asn()` (IPv4 + ASN width-preserving masking), `priv_mask_ipv6()`, `priv_basic_filter()` pipeline. Preserves RFC 1918, loopback, and well-known DNS IPs. Used by `bug-report.sh` and `net-check --privacy`
- `scripts/bug-report.sh`: privacy filter enabled by default — public IPs (#.#.#.#), ASN (AS****), IPv6 (#::#) are masked. Use `--no-privacy` for raw output. Removed old inline sed masking for ndnproxymain.conf
- `scripts/build-ipk.sh`: `lib/privacy.sh` added to BASE_DATA

## [0.16.16] - 2026-08-16

### Changed
- README: fix `REDIRECT` → `DNAT` in smartdns-redirect description, update `webui/lua/` file listing
- `scripts/check-privacy.sh`: exclude `CHANGELOG.md` from scan (historical records); add `KNOWN_FP` filter for conffile names (`ru-whitelist`) and functional domains (`rkn.gov.ru`)

## [0.16.15] - 2026-07-30

### Changed
- `lib/status.sh`: colored status marks (✓/✗/⚠), bold section headers; new `status_setup_colors()` with TTY-aware auto-detection
- `lib/status.sh`: `_status_parse_color_arg()` — `--color`/`--no-color` flag support for all status scripts
- `scripts/kee-status.sh`: passes `--color` to sub-scripts in `--details` mode for colored sub-output

## [0.16.14] - 2026-07-28

### Fixed
- `lib/lists.sh`: `list_count()` — missing `local` on `_cnt` var caused global namespace leak
- `lib/ip.sh`: `is_ipv4()` now validates each octet is 0–255 (previously `999.999.999.999` was accepted); `is_cidr()` reuses `is_ipv4()` for host-part validation
- `lib/ip.sh`: `detect_out_iface()` refactored to use `is_tunnel_iface()` via `_first_non_tunnel_default_iface()` helper — previously `sit*`, `gre*`, `vti*`, `ip6tnl*`, `xfrm*` were not excluded

### Changed
- `lib/common.sh`: `log()` / `log_error()` use `${0##*/}` / `${tag%.sh}` instead of `$(basename "$0" .sh)` — eliminates subshell fork per log call
- `lib/common.sh`: `format_age()` uses `printf '%s\n'` (was `echo`) — consistent with rest of file
- `tests/run-all.sh`: non-executable test files now emit `SKIP` warning instead of silently skipping

### Tests
- `tests/test-lib-ip.sh`: `is_ipv4` octet-range tests; `cidr_sample_ips /30` case
- `tests/test-lib-common.sh`: `json_escape_val` tab escape; `json_kv_bool` no-arg default
- `tests/test-lib-lists.sh`: `list_read` / `list_count` failure on missing file

## [0.16.13] - 2026-07-28

### Changed
- `scripts/bug-report.sh`: rewritten diagnostic collection

## [0.16.12] - 2026-07-27

### Fixed
- `lib/status.sh`: `status_check_port()` — normalize IPv6 listen addresses from
  netstat to RFC 3986 `[addr]:port` format. Previously raw netstat output like
  `fdce:...:d24c:6053` was ambiguous (port indistinguishable from last IPv6 group).
  Now displays `[fdce:...:d24c]:6053`. Fixes display in smartdns-redirect
  "Upstream probe", smartdns-geo-conf "Ports", and webui status JSON.
  Sort: IPv4 (LAN, loopback) → IPv6 (LAN, loopback).

### Changed
- `lib/geo.sh`, `lib/ip.sh`, `lib/common.sh`: legal terminology

## [0.16.10] - 2026-07-27

### Added
- `lib/common.sh`: `detect_router_ip6()` — detect global-scope IPv6 address on
  br0 bridge (used by smartdns-redirect for automatic IPv6 DNS DNAT)

## [0.16.8] - 2026-07-12

### Added
- `kee-status.sh`: package versions shown in summary mode (without `--details`) —
  dim `vX.Y.Z` suffix after Alive/FAIL label

## [0.16.7] - 2026-07-11

### Added
- `lib/ip.sh`: `cidr_overlap_routes()` — finds routes in a routing table that overlap
  with a given CIDR (moved from `geo-split/scripts/route-check.sh` for reuse)

## [0.16.6] - 2026-07-11

### Fixed
- `bug-report.sh`: reachability test false positive when tunnel is default route —
  `ping -I <dev>` (SO_BINDTODEVICE) conflicts with routing when default goes to
  a different interface. Now uses `ping -I <src_ip>` to leverage policy routing rules.
  Both ICMP and HTTP probes are run for richer diagnostics (ping OK/FAIL + HTTP status code).

## [0.16.5] - 2026-06-29

### Added
- `lib/common.sh`: `get_ms()` millisecond timer, `json_kv`/`json_kv_bool` helpers
- `lib/ip.sh`: `is_tunnel_iface()` tunnel interface detection

## [0.16.4] - 2026-06-18

### Changed
- `lib/ip.sh`: `fill_routes_batch()` stamp files now store interface name
  (enables fast dev-mismatch detection by geo-split NDM hook without ip route fork)

## [0.16.3] - 2026-06-15

### Changed
- `lib/status.sh`: add declarative text output API (accumulator + emit pattern):
  `status_line`, `status_line_cont`, `status_section`, `status_blank`,
  `status_emit_text`. Refactored `status_show_*` helpers to use accumulator.
  Parallel to existing JSON accumulation API.

## [0.16.2] - 2026-06-15

### Changed
- `lib/status.sh`: add declarative JSON accumulation API (`status_detail`,
  `status_check_result`, `status_extra`, `status_emit_json`) — eliminates manual
  printf/json_kv boilerplate in status scripts.

## [0.16.1] - 2026-06-13

### Fixed
- `scripts/bug-report.sh`: MTU check no longer crashes script on routers with
  non-tunnel interfaces having MTU >= 1500 (set -e + `&&` chain in while pipeline).
  Now shows only tunnel MTU (informational, no ⚠ — reduced MTU is expected).

## [0.16.0] - 2026-06-13

### Fixed
- `lib/ip.sh`: `detect_out_iface()` now excludes `awg*` (AmneziaWG) from ISP auto-detection.
  Previously, if awg0 was the default route, it would be incorrectly returned as ISP interface.
- `scripts/bug-report.sh`: DNS `+nocookie` fix — Keenetic ndnproxy doesn't support
  EDNS COOKIE, caused empty "System resolver" output on all routers.

### Added
- `scripts/bug-report.sh`: routing effectiveness diagnostic — detects when geo-split
  is ineffective (routes to same interface as default + no Keenetic tunnel policy).
- `scripts/bug-report.sh`: edge-case diagnostics — IPv6 leak, full ip rule show,
  interface MTU, rp_filter, POSTROUTING NAT, ROUTE_OUT health check, crond status.
- `scripts/bug-report.sh`: Keenetic policy rules display (fwmark prio 100+).
- `scripts/bug-report.sh`: **client-path verification** section — simulates traffic
  from LAN client (`ip route get ... from <LAN> iif br0`) to prove policy routing works;
  split-routing verdict (GEO vs non-GEO interface comparison), ping through ROUTE_OUT,
  NAT/MASQUERADE detection for client traffic.

### Changed
- `scripts/bug-report.sh`: removed all hardcoded RU zone references (ya.ru, 77.88.8.8).
  Test targets now picked dynamically from user's `domains-resolved.txt` cache and live
  route tables. Non-GEO target (`1.1.1.1`) verified against tables before use.
  DNS/HTTP/routing checks now reflect the user's actual configured geo-zone.

## [0.15.0] - 2026-06-10

### Added
- `lib/zones.sh`: full ISO 3166-1 alpha-2 zone labels (249 countries/territories).
  Replaces deleted per-zone config files. Used by webui zone selector dropdown.

## [0.14.0] - 2026-06-08

### Added
- `lib/geo.sh`: 15+ new unions — FATF, AIIB, NDB, OPEC/OPEC+ (split), offshore,
  SWIFT-disconnected, Commonwealth, Francophonie, Lusophone, Global South,
  Mediterranean, Greater China, East Asia+ASEAN, CELAC, US/EU-sanctioned, internet_restricted
- `lib/geo.sh`: new "🚫 Sanctions & restrictions" section (us_sanctioned,
  eu_sanctioned, swift_cut, internet_restricted)

### Changed
- `lib/geo.sh`: UTF emoji icons added to every union comment (displayed as labels
  in WebUI union selector)
- `lib/geo.sh`: OPEC split into core OPEC (13 members) and OPEC+ (with allies)

## [0.13.0] - 2026-06-07

### Added
- `lib/geo.sh` — shared geo-zone library (40+ unions, `resolve_geo_zone()`)
- Multi-zone GeoIP support in geo-split (GEO_ZONE config, all 240 countries)
- Shared `/api/system/zones` endpoint for webui zone selection

### Changed
- Removed `smartdns-geo-conf/config/unions.conf` → data moved to `lib/geo.sh`

## [0.12.1] - 2026-06-02

### Fixed
- Package: `scripts/bug-report.sh` included in .ipk data (was missing)

## [0.12.0] - 2026-06-01

### Improved
- `scripts/bug-report.sh` — major diagnostic enhancement:
  - New section: service enabled/disabled state (symlink detection)
  - New section: user config.conf existence per package
  - New section: geo-split effective config (ROUTE_OUT, ROUTE_GW, ROUTE_IN, tables)
  - New section: tunnel interfaces list (nwg/awg/ovpn/tun/tap)
  - Routes section: ISP auto-detection via `detect_out_iface()` + `detect_gateway()`
  - Routes section: shows route type (via gateway vs scope-link) for both tables
  - WebUI upstream (stock httpd) reachability probe in connectivity section
  - Added `coreutils-touch` to opkg package grep
  - Added `watchdog` to logread filter
  - Added `/proc/net/fib_triestat` availability indicator
  - Increased logread tail from 15 to 20 lines

## [0.11.1] - 2026-06-01

### Changed
- `kee-status.sh`: parse status word from sub-script first line instead of
  fragile grep/exit-code heuristic; added echo separator between packages in `-d`

## [0.11.0] - 2026-06-01

### Added
- `lib/common.sh`: `is_service_enabled()` — checks if init.d symlink exists
  (used by hooks/cron to respect user disable)
- `scripts/kee-status.sh`: "Disabled" status in yellow for services with
  removed init.d symlink

## [0.10.0] - 2026-05-31

### Added
- `lib/ip.sh`: new `detect_gateway()` — auto-detects nexthop IP for ISP interface
  (main table first, fallback to Keenetic policy tables 4096+)
- `lib/ip.sh`: new `resolve_target_gateway()` — resolves ROUTE_GW config
  (auto/none/<ip>) for policy routing setup

### Changed
- `lib/ip.sh`: `fill_routes_batch()` accepts optional `$5` gateway arg;
  adds `via <gateway>` to routes when ISP interface has a nexthop —
  fixes Ethernet ISP compatibility (previously all routes were scope-link)

## [0.9.5] - 2026-05-29

### Added
- `scripts/bug-report.sh` — one-command diagnostics collector for forum bug reports;
  gathers firmware version, package versions, all service statuses (via `kee-status -d`),
  DNS checks, route/rule state, and log tails

## [0.9.4] - 2026-05-26

### Fixed
- `lib/ip.sh` — `detect_out_iface()` now checks main table default route first;
  fixes incorrect ISP detection on multi-WAN routers where backup ISP (e.g. LTE
  in Keenetic table 16384) appeared before active WISP in `ip route show table all`

## [0.9.3] - 2026-05-15

### Fixed
- `lib/status.sh` — uptime calculation now uses monotonic clock (`/proc/<pid>/stat`
  field 22) instead of `stat -t` wall-clock timestamps; fixes wrong uptime on routers
  with bad RTC battery (clock skew after NTP sync)
- `lib/common.sh` — `update_pid_file()` now stores boot-relative uptime (line 2)
  for clock-skew-immune marker file age calculation

### Changed
- `postinst` ensures `/opt/tmp` directory exists (runtime data moved from `/tmp`)

## [0.9.2] - 2026-05-12

### Added
- `kee-status` aggregated diagnostic command (`/opt/bin/kee-status`)
- `lib/status.sh` shared check/show functions for service diagnostics

### Changed
- `lib/ip.sh` — improved CIDR aggregation and ISP interface detection
- `lib/common.sh` — enhanced router IP detection logic
