#!/usr/bin/env bash
# Usage: export-t3code.sh CACHE_DIR DERIVATION
# Writes the T3 Code server and resource monitor that DERIVATION builds with to a file:// binary
# cache, along with any of their references that cache.nixos.org lacks. Nix then unpacks them only
# when a build needs them, and never uses a stale one, because it looks them up by store path.
set -euo pipefail

cache=$1
derivation=$2

rm -rf "$cache"
mkdir -p "$cache/nar"

requisites=$(nix-store --query --requisites "$derivation")
outputs=()
for package in server-unwrapped resource-monitor; do
  # Fails when nothing matches, so a renamed package cannot leave an incomplete cache.
  drvs=$(grep -E -- "-t3code-$package-[0-9][^/]*\.drv$" <<<"$requisites" | grep -vE -- '-vendor(-staging)?\.drv$')
  mapfile -t drvs <<<"$drvs"
  built=$(nix-store --realise "${drvs[@]}")
  mapfile -t -O "${#outputs[@]}" outputs <<<"$built"
done

paths=$(nix path-info --recursive --json --json-format 1 "${outputs[@]}" |
  jq -r 'to_entries[] | select(any(.value.signatures[]?; startswith("cache.nixos.org-1:")) | not) | .key')
while read -r path; do
  name=${path##*/}
  hash=${name%%-*}
  nar_hash=$(nix-store --query --hash "$path")
  nar_size=$(nix-store --query --size "$path")
  references=$(nix-store --query --references "$path" | sed 's|.*/||' | xargs)
  nix-store --dump "$path" | zstd -q -T0 -o "$cache/nar/$hash.nar.zst"
  cat >"$cache/$hash.narinfo" <<EOF
StorePath: $path
URL: nar/$hash.nar.zst
Compression: zstd
NarHash: $nar_hash
NarSize: $nar_size
References: $references
EOF
  echo "$path"
done <<<"$paths"

# Below cache.nixos.org's 40, so Nix asks this cache first.
printf 'StoreDir: /nix/store\nPriority: 10\n' >"$cache/nix-cache-info"
nix path-info --store "file://$cache?trusted=true" "${outputs[@]}" >/dev/null
du -sh "$cache"
