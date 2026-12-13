# Every output is sensitive, so plans and applies print none of them. Their
# The local-talos layer reads these values through remote state.
output "k8s_controlplanes" {
  description = "Kubernetes control plane nodes"
  value = { for hostname, config in local.k8s_control_plane_nodes : hostname => {
    ip = config.ip
  } }
  sensitive = true
}

output "k8s_workers" {
  description = "Kubernetes worker nodes"
  value = { for hostname, config in local.k8s_worker_nodes : hostname => {
    ip = config.ip
  } }
  sensitive = true
}

output "k8s_api_vip" {
  description = "Shared Kubernetes API address held by a healthy control plane"
  value       = local.k8s_api.ip
  sensitive   = true
}

output "k8s_api_hostname" {
  description = "DNS name of the shared Kubernetes API address"
  value       = local.k8s_api.hostname
  sensitive   = true
}

output "cluster_network" {
  description = "Kubernetes cluster network"
  value       = local.kuberack_network.network
  sensitive   = true
}

output "secret_id" {
  description = "Google Secret Manager secret ID for cross-layer access"
  value       = module.secrets.secret_id
  sensitive   = true
}

output "external_dns_username" {
  description = "MikroTik external-dns service account username"
  value       = "external-dns"
  sensitive   = true
}

output "kuberack_domain" {
  description = "Kuberack router domain name for API access"
  value       = local.kuberack.domain_name
  sensitive   = true
}

output "stationary_domain" {
  description = "Stationary router domain name for API access"
  value       = local.stationary.domain_name
  sensitive   = true
}

output "stationary_wg_outer_public_key" {
  description = "WireGuard public key of stationary's wg-outer interface for poenttoe"
  value       = module.wireguard.stationary_outer_public_key
  sensitive   = true
}

output "stationary_wg_direct_public_key" {
  description = "WireGuard public key of stationary's wg-direct interface for the break-glass client"
  value       = module.wireguard.stationary_direct_public_key
  sensitive   = true
}

output "wireguard_breakglass_conf" {
  description = "Complete WireGuard client configuration for the break-glass admin peer"
  value       = module.wireguard.breakglass_client_conf
  sensitive   = true
}
