resource "google_secret_manager_secret" "cloudflare" {
  secret_id = "cloudflare"

  replication {
    auto {}
  }

  version_destroy_ttl = "86400s"

  lifecycle {
    prevent_destroy = true
  }
}

# Ephemeral read keeps the high-privilege Account API Token out of Terraform state and plan files.
ephemeral "google_secret_manager_secret_version" "cloudflare" {
  secret = google_secret_manager_secret.cloudflare.id
}
