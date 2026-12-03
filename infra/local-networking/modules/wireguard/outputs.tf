output "stationary_outer_public_key" {
  description = "Public key of stationary's wg-outer interface to configure on poenttoe"
  value       = routeros_interface_wireguard.stationary_outer.public_key
}

output "stationary_direct_public_key" {
  description = "Public key of stationary's wg-direct interface for the break-glass client"
  value       = routeros_interface_wireguard.stationary_direct.public_key
}
