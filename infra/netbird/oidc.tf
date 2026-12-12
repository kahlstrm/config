resource "netbird_identity_provider" "google" {
  name = "Google"
  type = "google"
  # NetBird uses its built-in Google issuer and returns "" on refresh; passing a URL causes drift.
  issuer        = ""
  client_id     = local.netbird_oidc["google_oidc_client_id"]
  client_secret = local.netbird_oidc["google_oidc_client_secret"]
}
