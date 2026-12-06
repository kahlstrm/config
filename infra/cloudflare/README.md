# Cloudflare

Manages Cloudflare Account API Tokens (`cloudflare_account_token`) for `kalski.xyz` DNS-01 ACME and DNS record automation. Applied only from a maintainer's machine, after `hetzner-infra` (which provides `poenttoe`'s public IPv4/IPv6 addresses via remote state).

## Bootstrap

1. Create an **Account API Token** in the Cloudflare dashboard (**Manage Account → Account API Tokens**) with:
   - `Account → Account API Tokens → Edit`
   - `Zone → Zone → Read` (scoped to `kalski.xyz`)
   - `Zone → DNS → Edit` (scoped to `kalski.xyz`; Cloudflare requires the creating token to hold every zone permission it grants)
2. Provision the `cloudflare` Secret Manager secret if it does not exist yet:
   ```sh
   cd infra/cloudflare && terraform init && terraform apply -target=google_secret_manager_secret.cloudflare
   ```
3. Store the bootstrap token in Secret Manager (from `infra/`):
   ```sh
   just edit cloudflare
   ```
   ```json
   {
     "api_token": "<bootstrap-account-api-token>"
   }
   ```
4. Apply the layer:
   ```sh
   cd infra/cloudflare && terraform plan && terraform apply
   ```

The bootstrap token is read via an `ephemeral` Secret Manager version so it never enters Terraform state. The six minted DNS-scoped token values (`Zone Read` + `DNS Write` on `kalski.xyz`) are stored in this layer's GCS state; see [docs/design/secrets.md](../../docs/design/secrets.md).

## Delivering Tokens

Pipe each token directly into its destination without printing it to the terminal. For SOPS hosts (example for `poenttoe`, from the private `secrets` repo):

```sh
(set -euo pipefail && token=$(terraform -chdir="$HOME/config/infra/cloudflare" output -json tokens | jq -er '.poenttoe') && test -n "$token" && printf 'CLOUDFLARE_DNS_API_TOKEN=%s\n' "$token" | sops --encrypt --input-type binary --output-type binary --filename-override hosts/poenttoe/cloudflare.env /dev/stdin > hosts/poenttoe/cloudflare.env.tmp && mv hosts/poenttoe/cloudflare.env.tmp hosts/poenttoe/cloudflare.env)
```

For Secret Manager bundles, load the value into a variable or clipboard and update the target key with `just edit <layer>`.

| Output key | Target | Format / key |
| :--- | :--- | :--- |
| `poenttoe` | Private SOPS repo `hosts/poenttoe/cloudflare.env` | `CLOUDFLARE_DNS_API_TOKEN=<value>` |
| `zima` | Private SOPS repo `hosts/zima/cloudflare.env` | `CLOUDFLARE_DNS_API_TOKEN=<value>` |
| `pannu` | Private SOPS repo `hosts/pannu/cloudflare.env` | `CLOUDFLARE_DNS_API_TOKEN=<value>` |
| `local-kubernetes` | `just edit local-kubernetes` | `cloudflare_api_token` |
| `local-networking` | `just edit local-networking` | `cf_dns_api_token` |
| `hetzner-infra` | `just edit hetzner-infra` | `cf_dns_api_token` |

## Rotating a Token

Cloudflare does not roll token secrets in place via Terraform. Replace a single token with `-replace` (`create_before_destroy = true` mints the new token before revoking the old one, though the old token is revoked as soon as the apply finishes, so DNS API calls from that consumer can fail until you deliver and reload the new token):

```sh
cd infra/cloudflare && terraform apply -replace='module.tokens.cloudflare_account_token.dns["poenttoe"]'
```

Then immediately update the consumer's SOPS file or Secret Manager bundle without printing the value.
