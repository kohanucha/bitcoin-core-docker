#!/usr/bin/env sh
#
# Regenerate builder-keys.gpg from the canonical Guix builder keys:
#   https://github.com/bitcoin-core/guix.sigs/tree/main/builder-keys
#
# Run this from the repo root whenever a builder adds, removes, or
# rotates a release-signing key, then commit the updated builder-keys.gpg.
#
# Usage:
#   ./update-builder-keys.sh
#
set -eu

API="https://api.github.com/repos/bitcoin-core/guix.sigs/contents/builder-keys"
RAW="https://raw.githubusercontent.com/bitcoin-core/guix.sigs/main/builder-keys"
OUT="${1:-builder-keys.gpg}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

GNUPGHOME="$TMP/gnupg"
mkdir -m 700 "$GNUPGHOME"
export GNUPGHOME

echo "Fetching key list from guix.sigs…"
curl -fsSL "$API" | jq -r '.[].name' > "$TMP/names.txt"

echo "Downloading $(wc -l < "$TMP/names.txt") builder keys…"
while read -r name; do
    curl -fsSL -o "$TMP/$name" "$RAW/$name"
done < "$TMP/names.txt"

echo "Importing keys…"
gpg --batch --import "$TMP"/*.gpg >/dev/null

echo "Exporting keyring to $OUT…"
gpg --batch --export --output "$OUT"

echo "Done: $(gpg --list-keys 2>/dev/null | grep -c '^pub') keys in $OUT"
