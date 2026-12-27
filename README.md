# Keenetic Entware Extras

> ⚠️ **This is an independent community project.** It is **not** affiliated with, endorsed by, or supported by [Keenetic Ltd](https://keenetic.com). "Keenetic" is a trademark of Keenetic Ltd.

> 📖 **[Руководство пользователя (RU)](user-manual.ru.md)** — установка, настройка, диагностика.

A set of `.ipk` packages for Keenetic routers with Entware. Makes routing smarter, DNS faster, and network problems visible — all manageable from a web dashboard.

## What it does

- 🌍 **Split traffic by country** — send regional traffic through ISP, everything else through a tunnel (or vice versa)
- 🔗 **Smart DNS by region** — local domains resolve via nearby DNS, international — via encrypted channels
- ⚡ **Faster DNS for all devices** — clients get DNS responses directly, skipping the default proxy
- 🔍 **Network diagnostics** — one command checks if traffic goes where it should, detects anomalies, tests DNS integrity
- 📊 **Web dashboard** — monitor everything from your browser, edit configs, integrates into stock Keenetic UI
- 🛠 **System tweaks** — router tuning in one package; for now, compressed swap that keeps 128 MB routers responsive
- 🩺 **Safe updates** — Entware and these packages stay up to date, and a bad update is rolled back by itself

## Packages

### 🌍 geo-split

**Route traffic by country.**

Sends traffic to specific countries through one network path (e.g. ISP), and everything else through another (e.g. encrypted tunnel) — or vice versa. Works with GeoIP subnets and domain lists — resolves domains to IPs and routes them too.

- 240 countries + 40 regional alliances (EAEU, BRICS, EU, ASEAN…)
- Automatic failover on interface changes (NDM hook)
- CIDR aggregation: ~13K subnets → ~8.5K routes
- Uses policy routing (`ip rule` / `ip route`), not iptables — fully compatible with Keenetic per-device routing

→ [Details](geo-split/README.md) · [User Manual (RU)](geo-split/docs/user-manual.ru.md)

### 🔗 smartdns-geo-conf

**Smart DNS by region.**

Sends DNS queries for regional domains (`.ru`, `.рф`, `.by`…) to nearby DNS servers (Yandex, AdGuard), and everything else to international ones (Google, Cloudflare) over encrypted channels. Result: faster responses for local sites, reliable resolution for everything else.

- 15 DNS providers with multi-select
- Configurable geo-zones (single country or alliance)
- Optional tunnel interface binding for DNS integrity protection

→ [Details](smartdns-geo-conf/README.md) · [User Manual (RU)](smartdns-geo-conf/docs/user-manual.ru.md)

### ⚡ smartdns-redirect

**Faster DNS for all devices on your network.**

Intercepts DNS queries from LAN clients and sends them directly to a local resolver (SmartDNS, AdGuard Home, Unbound) instead of going through Keenetic ndnproxy. The router's own DNS is not affected.

- Measured improvement: ~130 ms → <80 ms
- Survives Keenetic iptables flushes (netfilter.d hook)
- Blocks DNS-over-TLS leaks from clients
- IPv6 support (automatic DNAT or REJECT with Happy Eyeballs fallback)

→ [Details](smartdns-redirect/README.md) · [User Manual (RU)](smartdns-redirect/docs/user-manual.ru.md)

### 🔍 net-check

**Network diagnostics toolkit.**

One command checks everything: is your traffic going where you think? Are DNS responses genuine? Is anyone intercepting your certificates? Supports per-interface comparison and privacy mode for safe sharing.

- 9 diagnostic modules: GeoIP egress, connectivity, IPv6 leak, DNS resolution, DNS leak, HTTP reachability, CDN geo-steering, TLS MITM detection, speed
- Deep single-resource check: `net-check.sh check youtube.com`
- JSON output for automation

→ [Details](net-check/README.md) · [User Manual (RU)](net-check/docs/user-manual.ru.md)

### 📊 webui

**Dashboard in your browser.**

Web panel on port `:8080` with live status of all services. Config editor with validation, zone/provider selectors, toggle switches. Integrates into the stock Keenetic dashboard — adds an Entware Extras card and a sidebar menu (can be turned off).

- One sign-in with the stock Keenetic UI, no separate password
- Schema-driven config editor for all packages
- Status API with shared-memory cache (low CPU even with multiple tabs)
- Auto-patches stock Keenetic UI bundles (KeeneticOS 5.0–5.2)
- System info: CPU, RAM, disk, uptime

→ [Details](webui/README.md) · [User Manual (RU)](webui/docs/user-manual.ru.md)

### 🛠 sys-tune

**System tweaks for the router.**

A home for system-level tweaks, with status and settings in the web dashboard. It has one tweak so far:

- **zram swap** — compressed swap in RAM, using the module that ships with the firmware. Turns itself on when the router has less than 256 MB RAM; the size is automatic (a quarter of RAM) or your own. On a 128 MB router it cut system CPU load from 70% to 8% and stopped out-of-memory kills.

→ [Details](sys-tune/README.md) · [User Manual (RU)](sys-tune/docs/user-manual.ru.md)

### 🩺 entware-care

**Keeps Entware up to date without breaking it.**

Saves the current packages and settings before every update. If a service or DNS that worked before stops working, or the router restarts midway, the previous versions come back by themselves.

- Checks for updates by itself (daily by default), a red counter in the web dashboard
- Update with one button, or automatically after each check: every day, week or month (by default it only checks)
- You choose what is installed automatically: these packages, all of Entware, or also its core (libc, busybox, opkg)
- Health checks: free space, services, DNS, package database
- New default settings after updates: compare with yours and take only the changes you want

→ [Details](entware-care/README.md) · [User Manual (RU)](entware-care/docs/user-manual.ru.md)

## Installation

### Prerequisites

Entware must be installed on your Keenetic router before using these packages. Follow the [official Keenetic guide for Entware installation](https://help.keenetic.com/hc/en-us/articles/360021214160-Installing-Entware-package-manager).

The installer script requires `curl` (not included in base Entware). Install it first:

```sh
opkg update && opkg install curl
```

### Quick install (recommended)

One command — configures the opkg feed, installs HTTPS support, and offers a package selection menu:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh
```

Install specific packages directly:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- geo-split webui
```

Install everything:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --all
```

### Manual install

```sh
# Add opkg feed
cat >> /opt/etc/opkg.conf << EOF
src/gz kee https://0xkee.github.io/keenetic-entware-extras/stable
src/gz aggr6 https://0xkee.github.io/aggregate6/stable/$(opkg print-architecture | awk '$3 == 150 { print $2 }')
EOF
opkg update

# Install (dependencies are resolved automatically)
opkg install geo-split smartdns-geo-conf smartdns-redirect net-check webui sys-tune entware-care
```

See [repository docs](releases/README.md) for channels (stable/dev), switching, and updating.

### Update

Re-run the install script — it detects already installed packages and upgrades them:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh
```

Or update the installed packages without the menu:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --upgrade
```

Or force reinstall of specific packages:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --force geo-split webui
```

Entware's own packages (busybox, curl, nginx, …) are upgraded separately: choose `S` in the installer menu, or run

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --upgrade-system
```

Several menu options can be combined, e.g. `s p 7`: system packages, then ours, then package 7. They run in the order entered. The options with "Extras packages" (`P`, `A`, `F`, `U`) do not touch Entware's own packages; to update everything, enter `s a`.

After a system upgrade the installer restarts webui and SmartDNS if they were affected, and keeps the stock Entware nginx disabled. The `--upgrade-system` flag does not ask for confirmation.

With [entware-care](#-entware-care) installed, you can do this from the web dashboard, or with `entware-care update` (these packages) and `entware-care update entware` (Entware packages). A bad update is rolled back.

Or upgrade everything manually via opkg:

```sh
opkg update && opkg upgrade
```

### Uninstall

One command — removes all packages and the opkg feed:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --uninstall
```

Or manually:

```sh
opkg remove entware-care sys-tune webui net-check smartdns-redirect smartdns-geo-conf geo-split geo-split-data aggregate6
opkg remove keenetic-entware-extras
sed -i '/kee/d' /opt/etc/opkg.conf
```

## Diagnostics

After installation, the `kee-status` command shows a summary of all services:

```sh
kee-status          # colored output
kee-status -d       # detailed — full status of each package
```

For bug reports — collects full system info (safe, no passwords or keys):

```sh
/opt/keenetic-entware-extras/scripts/bug-report.sh
```

## Requirements

- Keenetic router with **Entware** installed
- **KeeneticOS 5.0+**
- **RAM:** 128 MB supported, 256 MB or more recommended. On 128 MB routers, installing [sys-tune](#-sys-tune) is strongly recommended
- All package dependencies are installed automatically via opkg

## License

[MIT](LICENSE)
