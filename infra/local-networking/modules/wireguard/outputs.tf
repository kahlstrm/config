output "stationary_outer_public_key" {
  description = "Public key of stationary's wg-outer interface to configure on poenttoe"
  value       = routeros_interface_wireguard.stationary_outer.public_key
}

output "stationary_direct_public_key" {
  description = "Public key of stationary's wg-direct interface for the break-glass client"
  value       = routeros_interface_wireguard.stationary_direct.public_key
}

output "breakglass_client_conf" {
  description = "Complete WireGuard client configuration for the break-glass admin peer"
  sensitive   = true
  value       = <<-EOT
    [Interface]
    PrivateKey = ${routeros_wireguard_keys.breakglass.keys[0].private}
    Address = ${local.breakglass_client_ip}/32
    DNS = ${cidrhost(var.stationary_lan_cidr, 1)}

    [Peer]
    PublicKey = ${routeros_interface_wireguard.stationary_direct.public_key}
    PresharedKey = ${routeros_wireguard_keys.breakglass.keys[0].preshared}
    Endpoint = ${local.stationary_endpoint}:51821
    AllowedIPs = ${var.stationary_lan_cidr}, ${var.kuberack_lan_cidr}, ${local.direct_subnet_cidr}, ${local.outer_poenttoe_ip}/32
    PersistentKeepalive = 25
  EOT
}
