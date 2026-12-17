resource "google_secret_manager_secret" "netbird" {
  secret_id = "netbird"

  replication {
    auto {}
  }

  version_destroy_ttl = "86400s"

  lifecycle {
    prevent_destroy = true
  }
}

# Ephemeral read keeps the NetBird PAT out of Terraform state and plan files.
ephemeral "google_secret_manager_secret_version" "netbird" {
  secret = google_secret_manager_secret.netbird.id
}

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
