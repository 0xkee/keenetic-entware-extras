#!/bin/bash
# Tidy up GitHub releases:
#  - mark versions newer than stable as pre-release, clear the mark in stable
#  - delete old releases, keeping per package the newest KEEP and the stable one
# Git tags are never deleted, so any version can be rebuilt.
#
# Usage: scripts/tidy-releases.sh [--apply]    # default: only show the changes
# Env:   KEEP (default 15), GH_REPO (default: repo of the current directory)
# Requires: gh (authenticated)
set -euo pipefail

KEEP="${KEEP:-15}"
APPLY=false
[ "${1:-}" = "--apply" ] && APPLY=true
[[ "$KEEP" =~ ^[1-9][0-9]*$ ]] || { echo "KEEP must be a positive number" >&2; exit 1; }

REPO="${GH_REPO:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"

# Print the action, and run it with --apply
run() {
    local what="$1"; shift
    echo "$what"
    if $APPLY; then "$@" < /dev/null; fi
}

# stable_ver[<tag prefix>]=<version>, from <pkg>_<ver>_all.ipk in the channel.
# On an error or an empty list stop, so that a stable release is never deleted.
declare -A stable_ver=() seen=()
files="$(gh api "repos/$REPO/contents/stable?ref=gh-pages" --jq '.[].name')"
while IFS=_ read -r pkg ver _; do
    [ "$pkg" = "keenetic-entware-extras" ] && pkg="base"
    stable_ver[$pkg]="$ver"
done < <(grep '_all\.ipk$' <<< "$files" || true)
[ "${#stable_ver[@]}" -gt 0 ] || { echo "Cannot read the stable channel" >&2; exit 1; }

releases="$(gh release list -R "$REPO" -L 1000 --json tagName,isPrerelease \
    --jq '.[] | "\(.tagName) \(.isPrerelease)"' \
    | grep -E '^[a-z-]+-v[0-9]+\.[0-9]+\.[0-9]+ ' | sort -rV)"

while read -r tag pre; do
    pkg="${tag%-v*}" ver="${tag##*-v}"
    stable="${stable_ver[$pkg]:-0}"
    seen[$pkg]=$(( ${seen[$pkg]:-0} + 1 ))

    if [ "$ver" = "$stable" ]; then
        if $pre; then
            run "stable:      $tag" gh release edit "$tag" -R "$REPO" --prerelease=false --latest=false
        fi
    elif [ "${seen[$pkg]}" -gt "$KEEP" ]; then
        run "delete:      $tag" gh release delete "$tag" -R "$REPO" --yes
    elif ! $pre && [ "$(printf '%s\n' "$ver" "$stable" | sort -V | tail -1)" = "$ver" ]; then
        run "pre-release: $tag" gh release edit "$tag" -R "$REPO" --prerelease
    fi
done <<< "$releases"
$APPLY || echo "Nothing changed. Run with --apply to do it."
