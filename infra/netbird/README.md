# NetBird (`infra/netbird/`)

Declarative Terraform layer managing the self-hosted NetBird control plane on `poenttoe` over an SSH tunnel to its private listener (`http://localhost:8080`).

## Secrets (`netbird` in GCP Secret Manager)

```json
{
  "pat": "nbp_..."
}
```

The PAT is read via `ephemeral "google_secret_manager_secret_version"` so it is never written to Terraform state. Configure external OIDC (e.g. Google) in the NetBird Admin UI rather than Terraform so its `client_secret` stays out of GCS state.

## DNS

- **`admin` peers:** No NetBird DNS override—workstation/device resolvers stay untouched so VPN DNS cannot break local resolution.
- **`media` peers:** A NetBird DNS zone `zima.kalski.xyz`, distributed only to `media`, with a wildcard CNAME `*.zima.kalski.xyz` → `zima`'s NetBird peer name (`zima.netbird.selfhosted`). The NetBird client resolves it locally, so Jellyfin's public certificate matches without exposing LAN DNS (`10.1.1.1`) and without hard-coding a NetBird IP. The target assumes `zima` enrolls with the DNS label `zima` (`var.zima_dns_label`).

## Exit node

`homelab-exit` (`0.0.0.0/0`) is offered to `admin` peers but off by default (`skip_auto_apply = true`). Turn it on with `netbird networks select -a homelab-exit` and off with `netbird networks deselect homelab-exit`. Without `-a`, `select` replaces the whole selection and drops the LAN routes.

## First-time setup

1. Create the Terraform-managed secret resource:
   ```sh
   cd ~/config/infra/netbird && terraform init && terraform apply -target=google_secret_manager_secret.netbird
   ```
2. Forward the private listener (`localhost` bypasses `HTTP_PROXY` and matches the dashboard OAuth callback):
   ```sh
   ssh -N -L 8080:127.0.0.1:8080 poenttoe.kalski.xyz
   ```
   Open `http://localhost:8080`, create the owner account, delete the seeded `Default` allow-all policy, and mint a PAT under **Team -> Users -> Access Tokens**.
3. Save the PAT to GCP Secret Manager from `infra/`:
   ```sh
   just edit netbird
   ```
4. With the SSH tunnel still open, apply the NetBird configuration:
   ```sh
   cd ~/config/infra/netbird && terraform plan && terraform apply
   ```
5. Store the single-use, 24h-expiring router setup keys (`terraform output -raw zima_setup_key` and `pannu_setup_key`) encrypted in the private secrets repository (one file per router). From the repository root (`~/config`), run `nix flake update secrets` and deploy `zima` and `pannu` within the 24-hour key window. To re-enroll a rebuilt router later, run `terraform apply -replace='netbird_setup_key.router["<host>"]'`.
6. After `zima` enrolls, run `terraform plan`: the `zima_single_peer` and `zima_dns_label` checks warn until exactly one `zima` peer exists with the DNS label `zima`. When re-enrolling a rebuilt `zima`, delete its old peer first so the new one keeps the label.
