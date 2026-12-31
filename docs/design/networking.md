# Networking

RouterOS configuration, certificates, firewall ownership, and hardware recovery for `stationary` and `kuberack` (managed in `infra/local-networking/`).

## Decisions

- **Monthly router certificate issuance with new keys and pinned chains.** Router TLS certificates are ordered with a fresh key on the first apply of each month, installed under a per-issuance name with `create_before_destroy`, and rebound on `api_ssl` and `www_ssl`. Every Let's Encrypt intermediate and cross-signed root is pinned in its own module and never touched by renewals; an installed pinned cert is kept even if its published content changes, and leaf issuance asserts that its issuer key is already pinned before rebinding. This avoids `for_each` plan-time unknowns and RouterOS's certificate deduplication/overwrite hazards.
- **Single-source firewall and bootstrap ownership.** Static firewall rules, address lists, and filter ordering are owned by `infra/local-networking/modules/bootstrap/firewall.tf`, which also renders `bootstrap/generated/*.rsc`. Dynamic router rules stay unmanaged. Keeping both in one module prevents drift between fresh-router commissioning and steady-state Terraform.
- **`prevent_destroy` on critical router connectivity.** Management addresses, inter-site and WAN routes, the WAN IPv6 client, and the routers' REST/API services carry `prevent_destroy` so an accidental plan cannot lock out router access; intentional removals lift it in the same change.
- **No Terraform `local-exec` provisioners.** One-off maintenance runs through the target system's API as a separate documented step so Terraform plans stay hermetic and predictable.
- **Scoped PoE power-cycle scripts on `kuberack`.** `kuberack` defines one RouterOS script per PoE-out port (`ops-poe-cycle-ether1` through `-ether8`, each running a 10 s power-cycle with `dont-require-permissions`) rather than naming scripts after cluster nodes or granting broad `write` rights. Naming by port prevents a moved cable from cycling the wrong node, and scoped scripts avoid exposing firewall or user changes.
- **WAN CAKE queues kept defined but disabled.** Both routers keep `enable_cake = true` (retaining `wan-cake`, its queue types, and LAN-only FastTrack rules) with `cake_disabled = true`, avoiding a static upload cap while leaving shaping quick to re-enable or re-tune.
