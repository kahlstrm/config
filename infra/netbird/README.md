# NetBird (`infra/netbird/`)

Declarative Terraform layer managing the self-hosted NetBird control plane on `poenttoe` over its private HTTPS admin listener (`https://netbird-admin.kalski.xyz`, LAN-only DNS over `wg-outer` with Cloudflare DNS-01 TLS and `403` outside `wg-outer`/loopback).

## Secrets (`netbird` in GCP Secret Manager)

```json
{
  "pat": "nbp_..."
}
```

The PAT is read via `ephemeral "google_secret_manager_secret_version"` so it is never written to Terraform state. Configure external OIDC (e.g. Google) in the NetBird Admin UI rather than Terraform so its `client_secret` stays out of GCS state.

Routing, ACL and DNS decisions live in [docs/design/vpn.md](../../docs/design/vpn.md).

## Exit node

`homelab-exit` (`0.0.0.0/0`) is offered to `admin` peers but off by default (`skip_auto_apply = true`). Turn it on with `netbird networks select -a homelab-exit` and off with `netbird networks deselect homelab-exit`. Without `-a`, `select` replaces the whole selection and drops the LAN routes.

## First-time setup

1. Create the Terraform-managed secret resource:
   ```sh
   cd ~/config/infra/netbird && terraform init && terraform apply -target=google_secret_manager_secret.netbird
   ```
2. Open `https://netbird-admin.kalski.xyz` from LAN (until the DNS-01 certificate is issued—or for break-glass—use `ssh -N -L 8080:127.0.0.1:8080 poenttoe.kalski.xyz` at `http://localhost:8080`), create the owner account, and create an Admin Service User token under **Team -> Service Users**.
3. Save the token to GCP Secret Manager from `infra/`:
   ```sh
   just edit netbird
   ```
4. Apply the NetBird configuration directly over `wg-outer` (override with `-var="management_url=http://localhost:8080"` if using the SSH break-glass tunnel; this also imports and disables the seeded `Default` allow-all policy automatically—if `Default` was already deleted manually, recreate a disabled policy named `Default` in the UI before applying):
   ```sh
   cd ~/config/infra/netbird && terraform plan && terraform apply
   ```
5. Store the single-use, 24h-expiring router setup keys (`terraform output -raw zima_setup_key` and `pannu_setup_key`) encrypted in the private secrets repository (one file per router). From the repository root (`~/config`), run `nix flake update secrets` and deploy `zima` and `pannu` within the 24-hour key window. To re-enroll a rebuilt router later, run `terraform apply -replace='netbird_setup_key.router["<host>"]'`.
6. Give each user access by setting their **Auto-assigned Groups** to `admin` or `media` under **Team -> Users** after their first Google sign-in; a user in neither group matches no policy.
7. After `zima` enrolls, run `terraform plan`: the `zima_single_peer` and `zima_dns_label` checks warn until exactly one `zima` peer exists with the DNS label `zima`. When re-enrolling a rebuilt `zima`, delete its old peer first so the new one keeps the label.
