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
- **`media` peers:** Split DNS for `*.zima.kalski.xyz` → `zima`'s NetBird IP (added in `media.tf` once `zima` enrolls) so Jellyfin HTTPS certificates match without exposing LAN DNS (`10.1.1.1`).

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
6. Once `zima` enrolls and receives its NetBird IP, add the split-DNS record for `*.zima.kalski.xyz` for the `media` group pointing to `zima`'s NetBird IP (follow-up after initial enrollment).
