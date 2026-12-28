#!/bin/sh
# WebUI dictionaries: every text is translated, no broken {names} or plural forms.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
if ! command -v node > /dev/null 2>&1; then
    echo "SKIP: needs Node.js"
    exit 0
fi
node "$ROOT/scripts/i18n-check.mjs"
