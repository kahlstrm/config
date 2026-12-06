output "zima_setup_key" {
  description = "Single-use, 24h-expiring NetBird setup key for zima"
  value       = netbird_setup_key.router["zima"].key
  sensitive   = true
}

output "pannu_setup_key" {
  description = "Single-use, 24h-expiring NetBird setup key for pannu"
  value       = netbird_setup_key.router["pannu"].key
  sensitive   = true
}
