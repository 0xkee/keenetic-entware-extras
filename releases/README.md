# opkg Repository — keenetic-entware-extras

Pre-built `.ipk` packages for Keenetic routers running Entware.

## Channels

| Channel | URL | Description |
|---------|-----|-------------|
| **stable** | `https://0xkee.github.io/keenetic-entware-extras/stable` | Recommended. Tested releases |
| **dev** | `https://0xkee.github.io/keenetic-entware-extras/dev` | Bleeding edge. Latest builds |

On the GitHub releases page, versions that are only in **dev** are marked *Pre-release*. The mark is removed when a version reaches **stable**. The page keeps the last five releases of each package and the versions in **stable**; older versions remain as git tags.

## Quick Setup

Add the **stable** repository (recommended):

```sh
cat >> /opt/etc/opkg.conf << EOF
src/gz kee https://0xkee.github.io/keenetic-entware-extras/stable
src/gz aggr6 https://0xkee.github.io/aggregate6/stable/$(opkg print-architecture | awk '$3 == 150 { print $2 }')
EOF
opkg update
```

## Switch Channel

With [`entware-care`](../entware-care) (or in its settings in the WebUI):

```sh
entware-care channel dev      # or stable
```

Without it, from stable to dev:

```sh
sed -i -E '/^src\/gz (kee|aggr6) /s#/stable(/|$)#/dev\1#' /opt/etc/opkg.conf
opkg update
```

From dev to stable:

```sh
sed -i -E '/^src\/gz (kee|aggr6) /s#/dev(/|$)#/stable\1#' /opt/etc/opkg.conf
opkg update
```

`opkg upgrade` never installs older versions: after a change from dev to stable
the installed packages stay as they are until stable catches up. To return to
the stable versions at once, run `entware-care downgrade`.

## Available Packages

| Package | Description |
|---------|-------------|
| `keenetic-entware-extras` | Shared libraries for all packages |
| `geo-split` | Geo-based policy routing (subnets + ip rules) |
| `geo-split-data` | Zone lists and GeoIP data |
| `smartdns-geo-conf` | SmartDNS geo-aware DNS configuration |
| `smartdns-redirect` | DNS redirect with netfilter hooks |
| `net-check` | Network connectivity diagnostics |
| `webui` | Web dashboard (nginx + Lua) |
| `sys-tune` | System tweaks, currently zram swap for low-RAM routers |
| `entware-care` | Package updates with automatic rollback, health checks |

All packages are `Architecture: all` — compatible with any Entware-supported Keenetic router (mipsel, mips, aarch64).

## Install

```sh
# Core libraries (dependency for all other packages)
opkg install keenetic-entware-extras

# Geo-based split routing
opkg install geo-split geo-split-data

# SmartDNS configuration
opkg install smartdns-geo-conf smartdns-redirect

# Network diagnostics
opkg install net-check

# Web dashboard
opkg install webui

# System tweaks, currently zram swap
opkg install sys-tune

# Package updates with automatic rollback
opkg install entware-care
```

## Update

```sh
opkg update && opkg upgrade
```

## Uninstall

```sh
# Remove individual packages
opkg remove entware-care
opkg remove sys-tune
opkg remove webui
opkg remove net-check
opkg remove smartdns-redirect smartdns-geo-conf
opkg remove geo-split geo-split-data

# Remove core libraries (last)
opkg remove keenetic-entware-extras

# Remove repository config
sed -i '/^src\/gz kee /d; /^src\/gz aggr6 /d' /opt/etc/opkg.conf
opkg update
```
