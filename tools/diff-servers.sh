#!/usr/bin/env bash
# Diff evaluated server toplevel .drv closures between a base git ref and target using dix.
# Usage: tools/diff-servers.sh [BASE_REF] [TARGET_REF]
#   BASE_REF defaults to origin/main (or HEAD~1 when HEAD already matches origin/main).
#   TARGET_REF defaults to the current working tree (.).
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
base_ref="${1:-}"
target_ref="${2:-.}"
hosts=(poenttoe zima pannu)

if [ -z "$base_ref" ]; then
  if git rev-parse --verify origin/main >/dev/null 2>&1 &&
    [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
    base_ref="origin/main"
  else
    base_ref="HEAD~1"
  fi
fi

base_sha=$(git rev-parse --verify "$base_ref")
base_flake="git+file://${repo_root}?rev=${base_sha}"
if [ "$target_ref" = "." ]; then
  target_flake="git+file://${repo_root}"
  target_label="working-tree"
else
  target_sha=$(git rev-parse --verify "$target_ref")
  target_flake="git+file://${repo_root}?rev=${target_sha}"
  target_label="${target_sha:0:7}"
fi

if command -v dix >/dev/null 2>&1; then
  dix_cmd=(dix)
else
  dix_cmd=(nix run --inputs-from "$repo_root" nixpkgs-unstable-nixos#dix --)
fi

echo "### Server derivation diff (\`${base_sha:0:7}\` -> \`${target_label}\`)"
echo ""
for host in "${hosts[@]}"; do
  attr="nixosConfigurations.${host}.config.system.build.toplevel.drvPath"
  base_drv=$(nix eval --raw "${base_flake}#${attr}")
  target_drv=$(nix eval --raw "${target_flake}#${attr}")
  echo "#### \`${host}\`"
  if [ "$base_drv" = "$target_drv" ]; then
    echo "No change."
    echo ""
    continue
  fi
  echo '```text'
  diff_out=$("${dix_cmd[@]}" --color=never diff "$base_drv" "$target_drv")
  printf '%s\n' "$diff_out" | grep -Ev 'crate-|\.patch|-vendor|\.tar\.' || true
  echo '```'
  echo ""
done
