#!/opt/bin/sh
# kee-install — bootstrap installer for keenetic-entware-extras opkg feed
# Usage:
#   Interactive:  curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh
#   With args:    curl -fsSL ... | sh -s -- geo-split webui
#   All packages: curl -fsSL ... | sh -s -- --all
#   Stable channel: curl -fsSL ... | sh -s -- --stable --all
#   Dev channel:    curl -fsSL ... | sh -s -- --dev --all
#   Force reinstall: curl -fsSL ... | sh -s -- --force --all
#   Update installed: curl -fsSL ... | sh -s -- --upgrade
#   Entware system packages: curl -fsSL ... | sh -s -- --upgrade-system
#   Uninstall:    curl -fsSL ... | sh -s -- --uninstall
#   Direct:       sh install.sh [--force] [--stable|--dev] [--upgrade] [--upgrade-system] [--all | --uninstall | package-names...]
# Exit code: 1 if any package failed, is not in the channel, or is unknown
set -eu

FEED_BASE="https://0xkee.github.io/keenetic-entware-extras"
FEED_NAME="kee"
AGGR6_FEED_BASE="https://0xkee.github.io/aggregate6"
AGGR6_FEED_NAME="aggr6"
CHANNEL=""
FORCE=false
UNINSTALL=false
CHANNEL_CHANGED=false

# ── Output helpers ───────────────────────────────────────────────
die()  { echo "❌ $*" >&2; exit 1; }
info() { echo "→ $*"; }
warn() { echo "⚠️  $*" >&2; }

# Indent opkg output for readability (line-buffered for real-time streaming)
indent() { while IFS= read -r line; do printf '     %s\n' "$line"; done; }

# Ask a yes/no question on the terminal (stdin may be a pipe); default is No
confirm() {
    local answer
    printf "  %s [y/N]: " "$1" >&2
    if [ -t 0 ]; then
        read -r answer
    else
        read -r answer </dev/tty
    fi
    case "$answer" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
    esac
    return 1
}

RETRY_DELAY=3  # seconds before the second download
WEBUI_LISTEN="/opt/keenetic-entware-extras/webui/config/listen.conf"  # written by webui

# ── Counters ─────────────────────────────────────────────────────
INSTALLED=0
UPGRADED=0
SKIPPED=0
UNAVAILABLE=0
FAILED=0
REMOVED=0
UNKNOWN=0

# ── Package catalog ──────────────────────────────────────────────
# Format: name|description (one entry per line)
# Note: geo-split-data is a dependency of geo-split, pulled automatically
CATALOG="keenetic-entware-extras|shared libraries, kee-status CLI
geo-split|split routing by GeoIP & domains
smartdns-geo-conf|SmartDNS config for DNS geo-splitting
smartdns-redirect|DNS DNAT to local resolver
net-check|network diagnostics toolkit
webui|web dashboard (port 8080)
sys-tune|system improvements (zram swap on low-RAM routers)
entware-care|package updates with automatic rollback"

PKG_COUNT=$(printf '%s\n' "$CATALOG" | wc -l)
ALL_PKGS=$(printf '%s\n' "$CATALOG" | cut -d'|' -f1 | tr '\n' ' ')

# Hidden kee-feed packages (not in menu, tracked for upgrades/uninstall)
KEE_HIDDEN_PKGS="geo-split-data aggregate6"
KEE_ALL_PKGS="$ALL_PKGS$KEE_HIDDEN_PKGS"

# Get package name by 1-based index (empty if out of range)
pkg_name() {
    printf '%s\n' "$CATALOG" | sed -n "${1}p" | cut -d'|' -f1
}

# Get package description by 1-based index
pkg_desc() {
    printf '%s\n' "$CATALOG" | sed -n "${1}p" | cut -d'|' -f2
}

# ── Version helpers (batch-optimized) ─────────────────────────────
# Caches: populated once by cache_version_info(), reused per menu line
_feed_versions=""
_installed_versions=""
_upgradable_cache=""

# Populate all version caches in 2 opkg calls + 1 file parse
cache_version_info() {
    printf "→ Checking installed packages..." >&2
    local idx="/opt/var/opkg-lists/${FEED_NAME}"
    if [ -f "$idx" ]; then
        # opkg keeps indices gzipped
        _feed_versions=$(gunzip -c < "$idx" 2>/dev/null \
            | awk '/^Package:/{p=$2} /^Version:/{print p" "$2}')
    fi
    _installed_versions=$(opkg list-installed 2>/dev/null || true)
    _upgradable_cache=$(opkg list-upgradable 2>/dev/null || true)
    printf "\r                                  \r" >&2
}

# Feed version for a package (from cached index)
pkg_feed_ver() {
    echo "$_feed_versions" | awk -v p="$1" '$1==p {print $2; exit}'
}

# True if a menu package is missing from the current channel.
# An unreadable index (no versions at all) does not count.
pkg_not_in_channel() {
    [ -n "$_feed_versions" ] || return 1
    case " $ALL_PKGS" in
        *" $1 "*) [ -z "$(pkg_feed_ver "$1")" ] ;;
        *) return 1 ;;
    esac
}

# Installed version for a package (from cached list)
# opkg list-installed format: "name - version"
pkg_installed_ver() {
    echo "$_installed_versions" | awk -v p="$1" '$1==p {print $3; exit}'
}

# Upgrade target version (from cached upgradable list, empty if none)
pkg_upgrade_ver() {
    echo "$_upgradable_cache" | awk -v p="$1" '$1==p {print $5; exit}'
}

# Upgradable kee package names including hidden deps (space-separated)
upgradable_pkgs() {
    for pkg in $KEE_ALL_PKGS; do
        echo "$_upgradable_cache" | grep -q "^${pkg} " && printf "%s " "$pkg"
    done
    return 0
}

# Upgradable Entware packages that are not ours, one per line
upgradable_sys_pkgs() {
    echo "$_upgradable_cache" | awk -v kee=" $KEE_ALL_PKGS " \
        '$2=="-" && $4=="-" && !index(kee, " " $1 " ") {print $1}'
}

# ── Header ───────────────────────────────────────────────────────
header() {
    echo ""
    echo "╔══════════════════════════════════════════════╗"
    echo "║   📦 keenetic-entware-extras · installer     ║"
    echo "║   github.com/0xkee/keenetic-entware-extras   ║"
    echo "╚══════════════════════════════════════════════╝"
    echo ""
}

# ── Preflight checks ────────────────────────────────────────────
check_entware() {
    if [ ! -d /opt/bin ] || [ ! -f /opt/bin/opkg ]; then
        die "Entware not found. Install Entware first:
    https://help.keenetic.com/hc/ru/articles/360021214160"
    fi
    echo "  ✅ Entware detected"
}

# An update by entware-care may restore opkg.conf and packages as they were
check_care_idle() {
    local pid
    pid=$(cat /opt/var/lib/entware-care/lock/pid 2>/dev/null || true)
    if [ -n "$pid" ] && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null \
        | grep -q entware-care; then
        die "Entware Care is working now (entware-care status). Try again when it is done."
    fi
}

# Entware Care keeps its own list of updates: refresh it for the new channel.
# Called at exit, because opkg runs one copy at a time.
refresh_care() {
    if $CHANNEL_CHANGED && [ -x /opt/bin/entware-care ]; then
        /opt/bin/entware-care check --background >/dev/null 2>&1 || true
    fi
}

check_root() {
    if [ "$(id -u)" != "0" ]; then
        die "Root privileges required. Run: su -c 'sh install.sh'"
    fi
}

# ── wget-ssl (HTTPS prerequisite) ────────────────────────────────
ensure_wget_ssl() {
    # Check if current wget supports HTTPS
    if /opt/bin/wget --help 2>&1 | grep -qi 'https'; then
        echo "  ✅ wget with HTTPS support"
        fix_wget_path
        return 0
    fi

    info "Installing wget-ssl (required for HTTPS feeds)..."
    opkg update >/dev/null 2>&1 || true
    opkg install wget-ssl 2>&1 | indent
    echo "  ✅ wget-ssl installed"

    fix_wget_path
}

fix_wget_path() {
    # BusyBox wget at /opt/usr/bin/wget may shadow /opt/bin/wget (wget-ssl)
    # in PATH. Fix by replacing the BusyBox symlink.
    if [ -L /opt/usr/bin/wget ]; then
        real_path=$(readlink -f /opt/usr/bin/wget 2>/dev/null || echo "")
        case "$real_path" in
            *busybox*)
                ln -sf /opt/bin/wget /opt/usr/bin/wget
                info "Fixed wget PATH priority (BusyBox → wget-ssl)"
                ;;
        esac
    fi
}

# ── Channel selection ────────────────────────────────────────────
# Resolve channel: CLI flag > existing feed > default (stable)
choose_channel() {
    # Already set via --stable or --dev flag
    if [ -n "$CHANNEL" ]; then
        return 0
    fi

    # Detect existing channel from opkg.conf
    existing=$(sed -n "s|^src/gz ${FEED_NAME} ${FEED_BASE}/\(.*\)|\1|p" \
        /opt/etc/opkg.conf 2>/dev/null || true)
    if [ -n "$existing" ]; then
        CHANNEL="$existing"
        return 0
    fi

    # Default to stable
    CHANNEL="stable"
}

# Interactive channel switcher (called from menu)
prompt_channel() {
    echo ""
    echo "  Select update channel:"
    echo ""
    echo "  1)  stable   — recommended, tested releases"
    echo "  2)  dev      — bleeding edge, latest builds"
    echo ""
    printf "  Current: %s. Choose [1/2], Enter = keep: " "$CHANNEL" >&2
    if [ -t 0 ]; then
        read -r ch_choice
    else
        read -r ch_choice </dev/tty
    fi

    case "$ch_choice" in
        2|[Dd]|[Dd][Ee][Vv])  CHANNEL="dev" ;;
        1|[Ss]|[Ss][Tt][Aa][Bb][Ll][Ee]) CHANNEL="stable" ;;
        "") return 0 ;;
        *)  warn "Unknown channel: $ch_choice (keeping $CHANNEL)"; return 0 ;;
    esac
    echo ""
    add_feed
    _add_extra_feed
    update_index force
}

# ── Feed configuration ──────────────────────────────────────────
add_feed() {
    feed_url="${FEED_BASE}/${CHANNEL}"

    # Check if feed exists with any channel
    if grep -q "^src/gz ${FEED_NAME} " /opt/etc/opkg.conf 2>/dev/null; then
        cur_url=$(sed -n "s|^src/gz ${FEED_NAME} ||p" /opt/etc/opkg.conf)
        if [ "$cur_url" = "$feed_url" ]; then
            echo "  ✅ Feed '${FEED_NAME}' already configured (${CHANNEL})"
            return 0
        fi
        # Channel changed — update in-place
        sed -i "s|^src/gz ${FEED_NAME} .*|src/gz ${FEED_NAME} ${feed_url}|" \
            /opt/etc/opkg.conf
        echo "  🔄 Feed updated: ${FEED_NAME} → ${feed_url}"
        CHANNEL_CHANGED=true
        # The index on disk belongs to the old channel
        rm -f "/opt/var/opkg-lists/${FEED_NAME}"
        return 0
    fi

    printf "src/gz %s %s\n" "$FEED_NAME" "$feed_url" >> /opt/etc/opkg.conf
    echo "  ✅ Feed added: ${FEED_NAME} → ${feed_url}"
}

# Add aggregate6 opkg feed (separate repository for aggregate6 binary)
# Uses per-architecture subdirectories: .../stable/mipsel-3.4/, .../dev/aarch64-3.10/ etc.
_add_extra_feed() {
    local name="$AGGR6_FEED_NAME"

    # Detect Entware architecture (e.g. mipsel-3.4, aarch64-3.10)
    local entware_arch
    entware_arch=$(opkg print-architecture 2>/dev/null | awk '$3 == 150 {print $2}')
    if [ -z "$entware_arch" ]; then
        warn "Cannot detect Entware architecture, skipping aggregate6 feed"
        return 0
    fi

    local feed_url="${AGGR6_FEED_BASE}/${CHANNEL}/${entware_arch}"

    if grep -q "^src/gz ${name} " /opt/etc/opkg.conf 2>/dev/null; then
        cur_url=$(sed -n "s|^src/gz ${name} ||p" /opt/etc/opkg.conf)
        if [ "$cur_url" = "$feed_url" ]; then
            return 0
        fi
        sed -i "s|^src/gz ${name} .*|src/gz ${name} ${feed_url}|" /opt/etc/opkg.conf
        echo "  🔄 Feed updated: ${name} → ${feed_url}"
        return 0
    fi

    printf "src/gz %s %s\n" "$name" "$feed_url" >> /opt/etc/opkg.conf
    echo "  ✅ Feed added: ${name} → ${feed_url}"
}

# ── Network helpers (opkg update fallbacks) ──────────────────────

# Run opkg update with a timeout (BusyBox has no timeout binary).
# Returns 0 on success, 1 on timeout/failure.
_opkg_update_with_timeout() {
    local secs="$1" tmp_out pid elapsed
    tmp_out="/tmp/kee-opkg-update-$$"

    opkg update > "$tmp_out" 2>&1 &
    pid=$!
    elapsed=0
    while [ "$elapsed" -lt "$secs" ]; do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" && { rm -f "$tmp_out"; return 0; }
            rm -f "$tmp_out"
            return 1
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done

    # Still running after timeout — kill it
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null || true
    rm -f "$tmp_out" /opt/tmp/opkg.lock
    return 1
}

# Find a tunnel interface IP that can reach bin.entware.net.
# Prints the working IP and returns 0, or returns 1 if none found.
_find_tunnel_ip() {
    local ifaces iface ip test_url spider_pid elapsed
    ifaces=$(ip link show up 2>/dev/null \
        | grep -oE '(nwg|awg|ovpn|wg)[0-9]+' || true)
    [ -z "$ifaces" ] && return 1

    test_url=$(sed -n 's|^src/gz [^ ]* \(http://bin\.entware\.net/[^ ]*\)|\1|p' \
        /opt/etc/opkg.conf | head -1)
    [ -z "$test_url" ] && return 1

    for iface in $ifaces; do
        ip=$(ip addr show "$iface" 2>/dev/null \
            | grep -oE 'inet [0-9.]+' | head -1 | cut -d' ' -f2)
        [ -z "$ip" ] && continue
        # Hard 8s timeout: GNU wget -T is per-operation, not total;
        # with default 20 retries a throttled host takes minutes.
        wget --bind-address="$ip" -T 5 --tries=1 -q --spider \
            "${test_url}/Packages.gz" >/dev/null 2>&1 &
        spider_pid=$!
        elapsed=0
        while [ "$elapsed" -lt 8 ]; do
            if ! kill -0 "$spider_pid" 2>/dev/null; then
                wait "$spider_pid" && { echo "$ip"; return 0; }
                break  # spider failed, try next iface
            fi
            sleep 1
            elapsed=$((elapsed + 1))
        done
        if kill -0 "$spider_pid" 2>/dev/null; then
            kill "$spider_pid" 2>/dev/null
            wait "$spider_pid" 2>/dev/null || true
        fi
    done
    return 1
}

# Download a single feed index: Packages.gz → /opt/var/opkg-lists/<name>
# Must stay gzipped: opkg ignores plain-text indices ("Unknown package")
# Usage: _download_feed <name> <url> [bind_ip]
_download_feed() {
    local name="$1" url="$2" bind_ip="${3:-}"
    local dest="/opt/var/opkg-lists/$name"
    local rc=0

    if [ -n "$bind_ip" ]; then
        wget --bind-address="$bind_ip" -T 10 --tries=2 -q -O - \
            "${url}/Packages.gz" > "${dest}.tmp" 2>/dev/null || rc=1
    else
        wget -T 10 --tries=2 -q -O - "${url}/Packages.gz" \
            > "${dest}.tmp" 2>/dev/null || rc=1
    fi

    if [ "$rc" -ne 0 ] || ! gunzip -t < "${dest}.tmp" 2>/dev/null; then
        rm -f "${dest}.tmp"
        return 1
    fi
    mv "${dest}.tmp" "$dest"
}

# Download ALL feed indices via a tunnel (bind to tunnel IP).
_download_all_feeds_via_tunnel() {
    local bind_ip="$1" ok=0 fname furl line
    while IFS= read -r line; do
        fname=$(echo "$line" | awk '{print $2}')
        furl=$(echo "$line" | awk '{print $3}')
        [ -z "$fname" ] || [ -z "$furl" ] && continue
        if _download_feed "$fname" "$furl" "$bind_ip"; then
            ok=$((ok + 1))
            echo "     ✅ $fname"
        else
            echo "     ❌ $fname"
        fi
    done <<EOF
$(grep '^src/gz ' /opt/etc/opkg.conf)
EOF
    [ "$ok" -gt 0 ]
}

# Download only kee + aggr6 feeds directly (GitHub Pages — works without tunnel).
_download_kee_feeds_direct() {
    local name furl ok=0
    for name in "$FEED_NAME" "$AGGR6_FEED_NAME"; do
        furl=$(sed -n "s|^src/gz ${name} ||p" /opt/etc/opkg.conf)
        [ -z "$furl" ] && continue
        if _download_feed "$name" "$furl"; then
            ok=$((ok + 1))
            echo "     ✅ $name"
        else
            echo "     ❌ $name"
        fi
    done
    [ "$ok" -gt 0 ]
}

update_index() {
    # Skip if index exists and is fresh (< 10 min old)
    # $1 = "force" to skip freshness check (e.g. after channel change)
    # A plain-text index (left by installer < 0.22.1) is unreadable for opkg
    idx_file="/opt/var/opkg-lists/${FEED_NAME}"
    if [ "${1-}" != "force" ] && ! $FORCE && [ -f "$idx_file" ] \
        && gunzip -t < "$idx_file" 2>/dev/null; then
        age=$(( $(date +%s) - $(date -r "$idx_file" +%s 2>/dev/null || echo 0) ))
        if [ "$age" -lt 600 ]; then
            echo "  ⏭  Package index is fresh ($(( age / 60 ))m ago)"
            return 0
        fi
    fi

    info "Updating package index..."

    # Strategy 1: try normal opkg update with 30s timeout
    if _opkg_update_with_timeout 15; then
        echo "  ✅ Package index updated"
        return 0
    fi

    # opkg update failed or timed out — try fallback downloads
    warn "opkg update failed (bin.entware.net may be unreachable)"
    info "Trying alternative download methods (this may take a while)..."

    # Strategy 2: find a working tunnel and download all feeds through it
    echo "  🔍 Looking for a working tunnel..."
    tunnel_ip=$(_find_tunnel_ip || true)
    if [ -n "$tunnel_ip" ]; then
        info "Downloading all feeds via tunnel ($tunnel_ip)..."
        if _download_all_feeds_via_tunnel "$tunnel_ip"; then
            echo "  ✅ Package indices downloaded via tunnel"
            return 0
        fi
    fi

    # Strategy 3: no tunnel — download only kee + aggr6 directly (GitHub Pages works)
    warn "No working tunnel found"
    info "Downloading kee feeds directly (GitHub Pages)..."
    if _download_kee_feeds_direct; then
        echo "  ✅ kee package indices downloaded"
        warn "Entware indices (bin.entware.net) not updated — route bin.entware.net through a tunnel to update"
        return 0
    fi

    # All strategies failed
    if [ -f "$idx_file" ]; then
        warn "Using stale package index"
        return 0
    fi
    die "Failed to update package index. Check network connectivity."
}

# ── Package installation ────────────────────────────────────────
# Run opkg, show its output and keep it in $_tmp.
# A failed download is tried once more: such failures are usually short.
run_opkg() {
    opkg "$@" 2>&1 | tee "$_tmp" | indent
    grep -qE "Failed to download|(size|sha256sum) mismatch" "$_tmp" 2>/dev/null || return 0
    echo "  🔁 Download failed, trying once more..."
    sleep "$RETRY_DELAY"
    opkg "$@" 2>&1 | tee "$_tmp" | indent
}

# First error opkg has reported in $_tmp, without the function name
opkg_error() {
    sed -n '/^Collected errors/,$s/^ \* \([a-z_0-9]*: \)\{0,1\}//p' "$_tmp" 2>/dev/null | head -n 1
}

install_pkg() {
    pkg="$1"
    _tmp="/tmp/kee-install-$$-${pkg}"

    if pkg_not_in_channel "$pkg"; then
        echo "  ⏭  $pkg — not available in the '$CHANNEL' channel yet"
        UNAVAILABLE=$((UNAVAILABLE + 1))
        return 0
    fi

    if $FORCE; then
        echo "  📦 $pkg (--force-reinstall)"
        run_opkg install --force-reinstall "$pkg"
        if grep -q "Collected errors" "$_tmp" 2>/dev/null; then
            echo "  ❌ $pkg — reinstall failed: $(opkg_error)"
            FAILED=$((FAILED + 1)); rm -f "$_tmp"; return 1
        fi
        rm -f "$_tmp"
        echo "  ✅ $pkg — reinstalled"
        INSTALLED=$((INSTALLED + 1))
        return 0
    fi

    # Use 'upgrade' for already-installed packages (also upgrades dependencies
    # like geo-split-data); use 'install' for fresh installs
    if pkg_installed_ver "$pkg" | grep -q .; then
        run_opkg upgrade "$pkg"
    else
        run_opkg install "$pkg"
    fi

    if grep -q "Collected errors" "$_tmp" 2>/dev/null; then
        # Non-fatal: opkg configured the package despite warnings
        # (e.g. remove_obsolesced_files for already-deleted files)
        if grep -q "Configuring ${pkg}\." "$_tmp" 2>/dev/null; then
            echo "  ⚠️  $pkg — installed with warnings"
            INSTALLED=$((INSTALLED + 1)); rm -f "$_tmp"; return 0
        fi
        echo "  ❌ $pkg — install failed: $(opkg_error)"
        FAILED=$((FAILED + 1)); rm -f "$_tmp"; return 1
    fi

    if grep -q "up to date" "$_tmp" 2>/dev/null; then
        rm -f "$_tmp"
        echo "  ⏭  $pkg — already up to date"
        SKIPPED=$((SKIPPED + 1))
    elif grep -q "Upgrading" "$_tmp" 2>/dev/null; then
        rm -f "$_tmp"
        echo "  ✅ $pkg — upgraded"
        UPGRADED=$((UPGRADED + 1))
    else
        rm -f "$_tmp"
        echo "  ✅ $pkg — installed"
        INSTALLED=$((INSTALLED + 1))
    fi
}

# ── Entware system packages ──────────────────────────────────────
# opkg waits for minutes on an unreachable host, so check it first
entware_reachable() {
    local url
    url=$(sed -n 's|^src/gz entware ||p' /opt/etc/opkg.conf | head -1)
    [ -z "$url" ] && return 0
    wget -T 8 --tries=1 -q --spider "${url}/Packages.gz" >/dev/null 2>&1
}

# List pending upgrades and ask for confirmation
confirm_system_upgrade() {
    echo ""
    echo "  📦 Entware system packages to upgrade:"
    echo ""
    for pkg in $(upgradable_sys_pkgs); do
        printf "      %-26s %s -> %s\n" "$pkg" \
            "$(pkg_installed_ver "$pkg")" "$(pkg_upgrade_ver "$pkg")"
    done
    echo ""
    echo "  💾 Free space on /opt: $(df -h /opt | awk 'END {print $(NF-2)}')"
    echo "  Do not interrupt the upgrade or power off the router."
    echo ""
    confirm "Continue?"
}

# Upgraded packages bring back files and daemons that our packages manage
restore_after_system_upgrade() {
    fix_wget_path

    case "$1" in
        *" nginx"*)
            # webui disables stock nginx (port 80 belongs to the Keenetic UI);
            # the upgrade restores its init script as executable
            if [ -x /opt/etc/init.d/S80nginx-webui ]; then
                if [ -x /opt/etc/init.d/S80nginx ]; then
                    chmod -x /opt/etc/init.d/S80nginx
                fi
                info "Restarting webui..."
                /opt/etc/init.d/S80nginx-webui restart >/dev/null 2>&1 \
                    || warn "webui did not restart — run kee-status"
            fi
            ;;
    esac

    case "$1" in
        *" smartdns "*)
            # The upgrade restores S38smartdns; if split DNS is disabled,
            # S37 start puts it away again and there is nothing to restart
            if [ -x /opt/etc/init.d/S37smartdns-conf ]; then
                /opt/etc/init.d/S37smartdns-conf start >/dev/null 2>&1 || true
                if [ -x /opt/etc/init.d/S38smartdns ]; then
                    info "Restarting SmartDNS..."
                    /opt/etc/init.d/S38smartdns restart >/dev/null 2>&1 \
                        || warn "SmartDNS did not restart — run kee-status"
                fi
            fi
            ;;
    esac
}

upgrade_system() {
    local list left pkg
    list=$(upgradable_sys_pkgs | tr '\n' ' ')
    if [ -z "$list" ]; then
        info "Entware system packages are up to date"
        return 0
    fi

    if ! entware_reachable; then
        warn "Entware repository is unreachable — system packages not upgraded"
        return 1
    fi

    echo ""
    info "Upgrading Entware system packages..."
    echo ""
    # One call for all: loads the package lists once
    # shellcheck disable=SC2086  # word splitting is intended
    opkg upgrade $list 2>&1 | indent

    # Packages still upgradable are the ones that failed
    if ! _upgradable_cache=$(opkg list-upgradable 2>/dev/null); then
        warn "Cannot check the result: opkg list-upgradable failed"
        return 1
    fi
    left=" $(upgradable_sys_pkgs | tr '\n' ' ')"
    for pkg in $list; do
        case "$left" in
            *" $pkg "*)
                echo "  ❌ $pkg — upgrade failed"
                FAILED=$((FAILED + 1))
                ;;
            *) UPGRADED=$((UPGRADED + 1)) ;;
        esac
    done

    restore_after_system_upgrade " $list"
    info "Other running services use the old versions until restarted — reboot the router when convenient"
}

# Do the selected items one by one, in the given order: package names
# and "@system" (Entware system packages)
run_selection() {
    local item titled=false
    for item in $1; do
        if [ "$item" = "@system" ]; then
            titled=false
            if ! upgrade_system; then
                FAILED=$((FAILED + 1))
                [ "$1" != "@system" ] || exit 1
            fi
            cache_version_info
            continue
        fi
        if ! $titled; then
            echo ""
            if $FORCE; then
                info "Reinstalling packages (forced)..."
            else
                info "Installing packages..."
            fi
            echo ""
            titled=true
        fi
        install_pkg "$item" || true
    done
}

# ── Package removal ──────────────────────────────────────────────
# Removal order: reverse of catalog (webui first, base last)
# geo-split-data and aggregate6 are added explicitly: they are not in the menu
UNINSTALL_ORDER="entware-care sys-tune webui net-check smartdns-redirect smartdns-geo-conf geo-split geo-split-data aggregate6 keenetic-entware-extras"

is_installed() {
    opkg status "$1" 2>/dev/null | grep -q "^Status:.* installed"
}

remove_pkg() {
    pkg="$1"
    if ! is_installed "$pkg"; then
        echo "  ⏭  $pkg — not installed"
        SKIPPED=$((SKIPPED + 1))
        return 0
    fi

    echo "  🗑  $pkg"
    # The pipe hides opkg's exit code, so check the result
    opkg remove "$pkg" 2>&1 | indent
    if ! is_installed "$pkg"; then
        echo "  ✅ $pkg — removed"
        REMOVED=$((REMOVED + 1))
    else
        echo "  ❌ $pkg — removal failed"
        FAILED=$((FAILED + 1))
    fi
}

remove_feed() {
    if grep -q "^src/gz ${FEED_NAME} " /opt/etc/opkg.conf 2>/dev/null; then
        sed -i "/^src\/gz ${FEED_NAME} /d" /opt/etc/opkg.conf
        echo "  ✅ Feed '${FEED_NAME}' removed from opkg.conf"
    else
        echo "  ⏭  Feed '${FEED_NAME}' not found in opkg.conf"
    fi
    sed -i "/^src\/gz ${AGGR6_FEED_NAME} /d" /opt/etc/opkg.conf
}

# Installed packages that "uninstall all" removes, one per line
removable_pkgs() {
    for pkg in $UNINSTALL_ORDER; do
        if pkg_installed_ver "$pkg" | grep -q .; then
            echo "$pkg"
        fi
    done
}

# List what will be removed and ask for confirmation
confirm_uninstall() {
    echo ""
    echo "  🗑  These packages and the opkg feed will be removed:"
    echo ""
    removable_pkgs | sed 's/^/      /'
    echo ""
    confirm "Uninstall everything?"
}

do_uninstall() {
    echo ""
    echo "🗑  Uninstalling keenetic-entware-extras..."
    echo ""

    for pkg in $UNINSTALL_ORDER; do
        remove_pkg "$pkg"
    done

    echo ""
    remove_feed

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "📊 Done: ✅ $REMOVED removed | ⏭  $SKIPPED skipped | ❌ $FAILED failed"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
}

# ── TTY detection ────────────────────────────────────────────────
# Check if interactive input is possible.
# stdin may be a pipe (curl|sh) — fall back to /dev/tty.
# /dev/tty may exist but not be functional (ssh without -t flag).
has_tty() {
    [ -t 0 ] && return 0
    # Actually try opening /dev/tty in a subshell
    (exec 0</dev/tty) 2>/dev/null
}

# ── Interactive menu ─────────────────────────────────────────────
show_menu() {
    echo ""
    echo "  📡 Channel: $CHANNEL"
    echo ""
    echo "  Available packages:"
    echo ""

    i=1
    _menu_upgr_count=0
    _menu_new_count=0
    while [ "$i" -le "$PKG_COUNT" ]; do
        name=$(pkg_name "$i")
        desc=$(pkg_desc "$i")
        feed_ver=$(pkg_feed_ver "$name")
        inst_ver=$(pkg_installed_ver "$name")
        upgr_ver=$(pkg_upgrade_ver "$name")

        if [ -n "$upgr_ver" ]; then
            icon="🔄"
            ver_text="${inst_ver} -> ${upgr_ver}"
            _menu_upgr_count=$((_menu_upgr_count + 1))
        elif [ -n "$inst_ver" ]; then
            icon="✅"
            ver_text="${inst_ver}"
        elif pkg_not_in_channel "$name"; then
            i=$((i + 1))
            continue  # nothing to offer; the other numbers stay the same
        else
            icon="· "
            ver_text="${feed_ver} new"
            _menu_new_count=$((_menu_new_count + 1))
        fi

        # icon is always 2 visual columns; ver_text is ASCII — %-18s pads reliably
        printf "  %d)  %-24s %s %-18s %s\n" "$i" "$name" "$icon" "$ver_text" "$desc"
        i=$((i + 1))
    done

    # Check hidden kee packages for upgrades (e.g. geo-split-data)
    _hidden_upgr_list=""
    for _hp in $KEE_HIDDEN_PKGS; do
        _hp_upgr=$(pkg_upgrade_ver "$_hp")
        if [ -n "$_hp_upgr" ]; then
            _hp_inst=$(pkg_installed_ver "$_hp")
            _hidden_upgr_list="${_hidden_upgr_list:+$_hidden_upgr_list, }${_hp} ${_hp_inst} -> ${_hp_upgr}"
            _menu_upgr_count=$((_menu_upgr_count + 1))
        fi
    done
    if [ -n "$_hidden_upgr_list" ]; then
        echo "      + dependency updates: $_hidden_upgr_list"
    fi

    # Summary hint: what is pending and which key does it
    echo ""
    if [ "$_menu_upgr_count" -gt 0 ] && [ "$_menu_new_count" -gt 0 ]; then
        echo "  💡 Updates: ${_menu_upgr_count}, not installed: ${_menu_new_count} — press P to update, A to update and install the rest"
    elif [ "$_menu_upgr_count" -gt 0 ]; then
        echo "  💡 Updates: ${_menu_upgr_count} — press P to update"
    elif [ "$_menu_new_count" -gt 0 ]; then
        echo "  💡 Not installed: ${_menu_new_count} — enter package numbers or press A to install all"
    elif [ -n "$_feed_versions" ]; then
        echo "  ✅ Everything available is installed and up to date"
    fi

    # Entware system packages (upgraded separately from ours)
    _sys_upgr_list=$(upgradable_sys_pkgs)
    _sys_upgr_count=$(echo "$_sys_upgr_list" | grep -c . || true)
    if [ "$_sys_upgr_count" -gt 0 ]; then
        echo ""
        # shellcheck disable=SC2086  # joins lines with spaces
        echo "  📦 ${_sys_upgr_count} Entware system package update(s):" $_sys_upgr_list
    fi

    echo ""
    # Only the options that have something to do; A without new packages equals P
    if [ "$_menu_upgr_count" -gt 0 ]; then
        echo "  P)  Update installed Extras packages (${_menu_upgr_count})"
    fi
    if [ "$_menu_new_count" -gt 0 ]; then
        if [ "$_menu_upgr_count" -gt 0 ]; then
            echo "  A)  Update and install all Extras packages (${_menu_upgr_count} + ${_menu_new_count} new)"
        else
            echo "  A)  Install all Extras packages (${_menu_new_count})"
        fi
    fi
    if [ "$_sys_upgr_count" -gt 0 ]; then
        echo "  S)  Update Entware system packages (${_sys_upgr_count})"
    fi
    # Installed packages missing from the channel cannot be reinstalled
    _force_count=0
    for _fp in $(installed_pkgs); do
        pkg_not_in_channel "$_fp" || _force_count=$((_force_count + 1))
    done
    if [ "$_force_count" -gt 0 ]; then
        echo "  F)  Force reinstall installed Extras packages (${_force_count})"
    fi
    echo "  C)  Change channel (stable/dev)"
    echo "  U)  Uninstall all Extras packages ($(removable_pkgs | wc -l | tr -d ' '))"
    echo "  Q)  Quit"
    echo ""
}

read_choice() {
    # Prompt goes to stderr so it is not captured by $()
    printf "  Choose one or more, done in the order entered (e.g. s p 7), Enter = quit: " >&2
    if [ -t 0 ]; then
        read -r choice
    else
        read -r choice </dev/tty
    fi
    echo "$choice"
}

# Packages of the catalog that can be installed or are installed
available_pkgs() {
    for pkg in $ALL_PKGS; do
        if ! pkg_not_in_channel "$pkg" || pkg_installed_ver "$pkg" | grep -q .; then
            printf "%s " "$pkg"
        fi
    done
}

# Installed packages of the catalog
installed_pkgs() {
    for pkg in $ALL_PKGS; do
        if pkg_installed_ver "$pkg" | grep -q .; then
            printf "%s " "$pkg"
        fi
    done
}

# Parse a menu answer or command-line packages, in any combination.
# Sets: SEL_ITEMS  — packages and "@system" (Entware system packages),
#                    in the order entered, without duplicates
#       SEL_ACTION — c, u or q: works only on its own
#       FORCE      — true with f (alone: all installed packages)
parse_choice() {
    local token add item all_forced=false
    SEL_ITEMS="" SEL_ACTION=""
    for token in $(echo "$1" | tr ',' ' '); do
        add=""
        case "$token" in
            [Aa]|[Aa][Ll][Ll]|--all) add="$(available_pkgs)$(upgradable_pkgs)" ;;
            [Pp])
                add=$(upgradable_pkgs)
                [ -n "$add" ] || info "Our packages are up to date"
                ;;
            [Ss]) add="@system" ;;
            [Ff]) FORCE=true; all_forced=true ;;
            [Cc]) SEL_ACTION="${SEL_ACTION}c" ;;
            [Uu]) SEL_ACTION="${SEL_ACTION}u" ;;
            [Qq]) SEL_ACTION="${SEL_ACTION}q" ;;
            [1-9]|[1-9][0-9])
                add=$(pkg_name "$token")
                if [ -z "$add" ]; then
                    warn "Unknown package number: $token (skipping)"
                    UNKNOWN=$((UNKNOWN + 1))
                fi
                ;;
            *)
                case " $KEE_ALL_PKGS " in
                    *" $token "*) add="$token" ;;
                    *)
                        warn "Unknown option: $token (skipping)"
                        UNKNOWN=$((UNKNOWN + 1))
                        ;;
                esac
                ;;
        esac
        for item in $add; do
            case " $SEL_ITEMS " in
                *" $item "*) ;;
                *) SEL_ITEMS="${SEL_ITEMS:+$SEL_ITEMS }$item" ;;
            esac
        done
    done
    if $all_forced; then
        case "$SEL_ITEMS" in
            ""|@system)
                add=$(installed_pkgs)
                [ -n "$add" ] || info "No installed packages to reinstall"
                SEL_ITEMS="${SEL_ITEMS}${SEL_ITEMS:+${add:+ }}$add"
                ;;
        esac
    fi
}

# ── Summary ──────────────────────────────────────────────────────
# LAN address of the web UI, empty if it is not installed
webui_addr() {
    sed -n 's/^listen  *\([0-9.]*:[0-9]*\);.*/\1/p' "$WEBUI_LISTEN" 2>/dev/null | head -n 1
}

show_summary() {
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    parts=""
    [ "$INSTALLED" -gt 0 ] && parts="✅ $INSTALLED installed"
    [ "$UPGRADED" -gt 0 ]  && parts="${parts:+$parts | }🔄 $UPGRADED upgraded"
    [ "$SKIPPED" -gt 0 ]   && parts="${parts:+$parts | }⏭  $SKIPPED up to date"
    [ "$UNAVAILABLE" -gt 0 ] && parts="${parts:+$parts | }⏭  $UNAVAILABLE not in $CHANNEL"
    [ "$FAILED" -gt 0 ]    && parts="${parts:+$parts | }❌ $FAILED failed"
    echo "📊 Done: ${parts:-nothing to do}"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
    if [ "$FAILED" -gt 0 ]; then
        echo "  Something failed, see ❌ above. Run the installer again to retry."
    fi
    _ui_addr=$(webui_addr)
    if [ -n "$_ui_addr" ]; then
        echo "  Web UI: http://${_ui_addr}/custom/"
    fi
    echo "  Run kee-status to check service status."
    echo "  Docs: https://github.com/0xkee/keenetic-entware-extras"
    echo ""
}

# ── Main ─────────────────────────────────────────────────────────
main() {
    # Parse flags, collect remaining args
    remaining=""
    for arg in "$@"; do
        case "$arg" in
            --force)     FORCE=true ;;
            --stable)    CHANNEL="stable" ;;
            --dev)       CHANNEL="dev" ;;
            --uninstall) UNINSTALL=true ;;
            --upgrade)   remaining="${remaining:+$remaining }p" ;;
            --upgrade-system) remaining="${remaining:+$remaining }s" ;;
            *)           remaining="${remaining:+$remaining }$arg" ;;
        esac
    done

    header
    check_root
    check_entware
    check_care_idle
    trap refresh_care EXIT

    # Non-interactive uninstall
    if $UNINSTALL; then
        do_uninstall
        [ "$FAILED" -eq 0 ] || exit 1
        exit 0
    fi

    ensure_wget_ssl
    choose_channel
    add_feed
    _add_extra_feed
    update_index
    cache_version_info

    # Non-interactive: packages passed as arguments
    if [ -n "$remaining" ]; then
        parse_choice "$remaining"
        [ -z "$SEL_ACTION" ] || die "c, u and q work only in the menu"
        if [ -z "$SEL_ITEMS" ]; then
            info "Nothing to install"
            [ "$UNKNOWN" -eq 0 ] || exit 1
            exit 0
        fi
        run_selection "$SEL_ITEMS"
        show_summary
        [ $((FAILED + UNAVAILABLE + UNKNOWN)) -eq 0 ] || exit 1
        exit 0
    fi

    # Interactive mode requires a terminal
    if ! has_tty; then
        show_menu
        die "No terminal for interactive input.
    Use:  curl ... | sh -s -- --all
    Or:   curl ... | sh -s -- 1 3 5"
    fi

    # Interactive: show menu and prompt until something is done
    cli_force=$FORCE
    while true; do
        show_menu
        choice=$(read_choice)

        FORCE=$cli_force
        parse_choice "$choice"

        case "$SEL_ACTION" in
            "") ;;
            c|u|q)
                if [ -n "$SEL_ITEMS" ]; then
                    warn "c, u and q cannot be combined with other options"
                    continue
                fi
                case "$SEL_ACTION" in
                    c) prompt_channel; cache_version_info; continue ;;
                    u) confirm_uninstall || continue; do_uninstall; break ;;
                    q) echo "  Bye!"; exit 0 ;;
                esac
                ;;
            *) warn "Choose only one of c, u and q"; continue ;;
        esac

        if [ -z "$SEL_ITEMS" ]; then
            [ -z "$choice" ] || continue  # nothing valid chosen: ask again
            info "Nothing to install. Bye!"
            exit 0
        fi

        # Ask before anything is changed
        case " $SEL_ITEMS " in
            *" @system "*)
                if [ -n "$(upgradable_sys_pkgs)" ]; then
                    confirm_system_upgrade || continue
                fi
                ;;
        esac

        run_selection "$SEL_ITEMS"
        show_summary
        break
    done
    [ "$FAILED" -eq 0 ] || exit 1
}

main "$@"
