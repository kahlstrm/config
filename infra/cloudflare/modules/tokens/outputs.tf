output "token_ids" {
  description = "Cloudflare Account API Token IDs by consumer"
  value       = { for k, v in cloudflare_account_token.dns : k => v.id }
}

output "tokens" {
  description = "Cloudflare Account API Token values by consumer"
  sensitive   = true
  value       = { for k, v in cloudflare_account_token.dns : k => v.value }
}
