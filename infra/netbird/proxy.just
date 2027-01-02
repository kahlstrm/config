# Run inside the issuing Terraform root. Only public inventory travels in argv.
[no-cd]
encrypt $host $slot $secrets $keys $cli="terraform":
    #!/usr/bin/env bash
    set -euo pipefail
    umask 077
    [[ "$host" =~ ^[a-z0-9][a-z0-9-]*$ && "$slot" =~ ^[a-z0-9][a-z0-9-]*$ ]] || exit 1
    dir="$secrets/hosts/$host"
    recipient=$(jq -er --arg name "$host.kalski.xyz" '.hosts[$name] | select(test("^ssh-ed25519 [A-Za-z0-9+/=]+$"))' <<<"$keys")
    recovery=$(jq -er '.recovery | select(test("^age1[a-z0-9]+$"))' <<<"$keys")
    tmp=$(mktemp "$dir/.proxy.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    # Ignore unrelated creation rules in the Terraform checkout.
    "$cli" output -json proxy_tokens |
      jq -er --arg host "$host" --arg slot "$slot" '.[$host][$slot] | select(type=="string" and test("\\Anbx_[A-Za-z0-9]+\\z")) | "NB_PROXY_TOKEN=" + .' |
      sops --config /dev/null encrypt --filename-override proxy.bin --age "$recipient,$recovery" --input-type binary --output-type binary > "$tmp"
    jq -e --arg host "$recipient" --arg recovery "$recovery" '
      (.data | startswith("ENC[")) and
      ([.sops.age[].recipient] | sort) == ([$host,$recovery] | sort)' "$tmp" >/dev/null
    test ! -d "$dir/netbird-proxy.env"
    mv -f -- "$tmp" "$dir/netbird-proxy.env"
