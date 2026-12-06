output "secret_id" {
  description = "Google Secret Manager secret ID for this layer"
  value       = google_secret_manager_secret.cloudflare.secret_id
}

output "token_ids" {
  description = "Cloudflare Account API Token IDs by consumer"
  value       = module.tokens.token_ids
}

output "tokens" {
  description = "Cloudflare Account API Token values by consumer (pipe to SOPS / Secret Manager)"
  sensitive   = true
  value       = module.tokens.tokens
}
