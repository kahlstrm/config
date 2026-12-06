resource "google_secret_manager_secret" "netbird_oidc" {
  secret_id = "netbird-oidc"

  replication {
    auto {}
  }

  version_destroy_ttl = "86400s"

  lifecycle {
    prevent_destroy = true
  }
}

data "google_secret_manager_secret_version" "netbird_oidc" {
  secret = google_secret_manager_secret.netbird_oidc.id
}

locals {
  netbird_oidc = jsondecode(data.google_secret_manager_secret_version.netbird_oidc.secret_data)
}

resource "netbird_identity_provider" "google" {
  name = "Google"
  type = "google"
  # NetBird uses its built-in Google issuer and returns "" on refresh; passing a URL causes drift.
  issuer        = ""
  client_id     = local.netbird_oidc["google_oidc_client_id"]
  client_secret = local.netbird_oidc["google_oidc_client_secret"]
}
