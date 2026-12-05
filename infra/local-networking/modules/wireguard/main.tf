terraform {
  required_providers {
    routeros = {
      source                = "terraform-routeros/routeros"
      configuration_aliases = [routeros.kuberack, routeros.stationary]
    }
  }
}

locals {
  outer_stationary_ip  = "10.255.254.1"
  outer_poenttoe_ip    = "10.255.254.2"
  direct_stationary_ip = "10.253.1.1"
  direct_kuberack_ip   = "10.253.1.2"
  breakglass_client_ip = "10.253.1.10"
  direct_subnet_cidr   = "10.253.1.0/24"
  relay_stationary_ip  = "10.253.2.1"
  relay_kuberack_ip    = "10.253.2.2"
  stationary_endpoint  = var.stationary_endpoint != null ? var.stationary_endpoint : routeros_ip_cloud.stationary.dns_name
}

resource "routeros_ip_cloud" "stationary" {
  provider             = routeros.stationary
  ddns_enabled         = "yes"
  ddns_update_interval = "10m"
  update_time          = "yes"
  back_to_home_vpn     = "revoked-and-disabled"

  lifecycle {
    postcondition {
      condition     = var.stationary_endpoint != null || try(length(trimspace(self.dns_name)) > 0, false)
      error_message = "MikroTik IP Cloud DDNS has not registered dns_name yet (status: ${coalesce(self.status, "unknown")}). Wait for registration and re-run apply."
    }
  }
}

# --- Outer WireGuard tunnel (stationary -> poenttoe) for zero-trust UDP relay ---

resource "routeros_interface_wireguard" "stationary_outer" {
  provider    = routeros.stationary
  name        = "wg-outer"
  listen_port = 51820
  mtu         = 1420
  comment     = "Outer WireGuard tunnel to poenttoe UDP relay"
}

resource "routeros_ip_address" "stationary_outer" {
  provider  = routeros.stationary
  address   = "${local.outer_stationary_ip}/30"
  interface = routeros_interface_wireguard.stationary_outer.name
  comment   = "Outer WireGuard tunnel to poenttoe"
}

# Treat wg-outer as untrusted WAN so bootstrap firewall rules drop all input (!LAN)
# and all new forwarded traffic from poenttoe into stationary's LAN.
resource "routeros_interface_list_member" "stationary_outer_wan" {
  provider  = routeros.stationary
  interface = routeros_interface_wireguard.stationary_outer.name
  list      = "WAN"
  comment   = "Keep poenttoe outer tunnel untrusted"
}

resource "routeros_interface_wireguard_peer" "stationary_outer_poenttoe" {
  count                = var.poenttoe_outer_public_key != null ? 1 : 0
  provider             = routeros.stationary
  interface            = routeros_interface_wireguard.stationary_outer.name
  name                 = "poenttoe-outer"
  public_key           = var.poenttoe_outer_public_key
  allowed_address      = ["${local.outer_poenttoe_ip}/32"]
  endpoint_address     = var.poenttoe_endpoint
  endpoint_port        = "51820"
  persistent_keepalive = "25s"
  comment              = "Outbound anchor to poenttoe"
}

# --- Direct inner WireGuard (distance 150, check-gateway=ping) + break-glass ---

resource "routeros_interface_wireguard" "stationary_direct" {
  provider    = routeros.stationary
  name        = "wg-direct"
  listen_port = 51821
  mtu         = 1420
  comment     = "Direct WireGuard (kuberack + break-glass)"
}

resource "routeros_ip_address" "stationary_direct" {
  provider  = routeros.stationary
  address   = "${local.direct_stationary_ip}/24"
  interface = routeros_interface_wireguard.stationary_direct.name
  comment   = "Direct WireGuard"
}

resource "routeros_interface_list_member" "stationary_direct_lan" {
  provider  = routeros.stationary
  interface = routeros_interface_wireguard.stationary_direct.name
  list      = "LAN"
  comment   = "Allow LAN access via direct WireGuard"
}

resource "routeros_interface_list_member" "stationary_direct_mgmt" {
  provider  = routeros.stationary
  interface = routeros_interface_wireguard.stationary_direct.name
  list      = "MGMT_ALLOWED"
  comment   = "Allow management via direct WireGuard"
}

resource "routeros_interface_wireguard" "kuberack_direct" {
  provider    = routeros.kuberack
  name        = "wg-direct"
  listen_port = 51821
  mtu         = 1420
  comment     = "Direct WireGuard to stationary"
}

resource "routeros_ip_address" "kuberack_direct" {
  provider  = routeros.kuberack
  address   = "${local.direct_kuberack_ip}/24"
  interface = routeros_interface_wireguard.kuberack_direct.name
  comment   = "Direct WireGuard"
}

resource "routeros_interface_list_member" "kuberack_direct_lan" {
  provider  = routeros.kuberack
  interface = routeros_interface_wireguard.kuberack_direct.name
  list      = "LAN"
  comment   = "Allow LAN access via direct WireGuard"
}

resource "routeros_interface_list_member" "kuberack_direct_mgmt" {
  provider  = routeros.kuberack
  interface = routeros_interface_wireguard.kuberack_direct.name
  list      = "MGMT_ALLOWED"
  comment   = "Allow management via direct WireGuard"
}

resource "routeros_wireguard_keys" "direct_psk" {
  provider = routeros.stationary
  number   = 1
}

resource "routeros_interface_wireguard_peer" "stationary_direct_kuberack" {
  provider        = routeros.stationary
  interface       = routeros_interface_wireguard.stationary_direct.name
  name            = "kuberack-direct"
  public_key      = routeros_interface_wireguard.kuberack_direct.public_key
  preshared_key   = routeros_wireguard_keys.direct_psk.keys[0].preshared
  allowed_address = ["${local.direct_kuberack_ip}/32", var.kuberack_lan_cidr]
  comment         = "Kuberack direct site-to-site"
}

resource "routeros_interface_wireguard_peer" "kuberack_direct_stationary" {
  provider             = routeros.kuberack
  interface            = routeros_interface_wireguard.kuberack_direct.name
  name                 = "stationary-direct"
  public_key           = routeros_interface_wireguard.stationary_direct.public_key
  preshared_key        = routeros_wireguard_keys.direct_psk.keys[0].preshared
  allowed_address      = [local.direct_subnet_cidr, var.stationary_lan_cidr, "${local.outer_poenttoe_ip}/32"]
  endpoint_address     = local.stationary_endpoint
  endpoint_port        = "51821"
  persistent_keepalive = "25s"
  comment              = "Stationary direct site-to-site"
}

resource "routeros_wireguard_keys" "breakglass" {
  provider = routeros.stationary
  number   = 1
}

resource "routeros_interface_wireguard_peer" "stationary_breakglass" {
  provider        = routeros.stationary
  interface       = routeros_interface_wireguard.stationary_direct.name
  name            = "admin-breakglass"
  public_key      = routeros_wireguard_keys.breakglass.keys[0].public
  preshared_key   = routeros_wireguard_keys.breakglass.keys[0].preshared
  allowed_address = ["${local.breakglass_client_ip}/32"]
  comment         = "Break-glass admin peer"
}

resource "routeros_ip_route" "stationary_kuberack_direct" {
  provider      = routeros.stationary
  dst_address   = var.kuberack_lan_cidr
  gateway       = local.direct_kuberack_ip
  distance      = 150
  check_gateway = "ping"
  comment       = "Fallback route to Kuberack LAN via direct WireGuard"
  depends_on    = [routeros_ip_address.stationary_direct]

  lifecycle {
    prevent_destroy = true
  }
}

resource "routeros_ip_route" "kuberack_stationary_direct" {
  provider      = routeros.kuberack
  dst_address   = var.stationary_lan_cidr
  gateway       = local.direct_stationary_ip
  distance      = 150
  check_gateway = "ping"
  comment       = "Fallback route to Stationary LAN via direct WireGuard"
  depends_on    = [routeros_ip_address.kuberack_direct]

  lifecycle {
    prevent_destroy = true
  }
}

resource "routeros_ip_route" "kuberack_poenttoe_direct" {
  provider      = routeros.kuberack
  dst_address   = "${local.outer_poenttoe_ip}/32"
  gateway       = local.direct_stationary_ip
  distance      = 150
  check_gateway = "ping"
  comment       = "Fallback route to poenttoe via stationary direct WireGuard"
  depends_on    = [routeros_ip_address.kuberack_direct]
}

# --- Relayed inner WireGuard (distance 200, MTU 1340, zero-trust via poenttoe) ---

resource "routeros_interface_wireguard" "stationary_relay" {
  provider    = routeros.stationary
  name        = "wg-relay"
  listen_port = 51822
  mtu         = 1340
  comment     = "Relayed WireGuard (end-to-end encrypted via poenttoe UDP DNAT)"
}

resource "routeros_ip_address" "stationary_relay" {
  provider  = routeros.stationary
  address   = "${local.relay_stationary_ip}/30"
  interface = routeros_interface_wireguard.stationary_relay.name
  comment   = "Relayed WireGuard"
}

resource "routeros_interface_list_member" "stationary_relay_lan" {
  provider  = routeros.stationary
  interface = routeros_interface_wireguard.stationary_relay.name
  list      = "LAN"
  comment   = "Allow LAN access via relayed WireGuard"
}

resource "routeros_interface_list_member" "stationary_relay_mgmt" {
  provider  = routeros.stationary
  interface = routeros_interface_wireguard.stationary_relay.name
  list      = "MGMT_ALLOWED"
  comment   = "Allow management via relayed WireGuard"
}

resource "routeros_interface_wireguard" "kuberack_relay" {
  provider    = routeros.kuberack
  name        = "wg-relay"
  listen_port = 51822
  mtu         = 1340
  comment     = "Relayed WireGuard to stationary via poenttoe UDP DNAT"
}

resource "routeros_ip_address" "kuberack_relay" {
  provider  = routeros.kuberack
  address   = "${local.relay_kuberack_ip}/30"
  interface = routeros_interface_wireguard.kuberack_relay.name
  comment   = "Relayed WireGuard"
}

resource "routeros_interface_list_member" "kuberack_relay_lan" {
  provider  = routeros.kuberack
  interface = routeros_interface_wireguard.kuberack_relay.name
  list      = "LAN"
  comment   = "Allow LAN access via relayed WireGuard"
}

resource "routeros_interface_list_member" "kuberack_relay_mgmt" {
  provider  = routeros.kuberack
  interface = routeros_interface_wireguard.kuberack_relay.name
  list      = "MGMT_ALLOWED"
  comment   = "Allow management via relayed WireGuard"
}

resource "routeros_wireguard_keys" "relay_psk" {
  provider = routeros.stationary
  number   = 1
}

resource "routeros_interface_wireguard_peer" "stationary_relay_kuberack" {
  provider        = routeros.stationary
  interface       = routeros_interface_wireguard.stationary_relay.name
  name            = "kuberack-relay"
  public_key      = routeros_interface_wireguard.kuberack_relay.public_key
  preshared_key   = routeros_wireguard_keys.relay_psk.keys[0].preshared
  allowed_address = ["${local.relay_kuberack_ip}/32", var.kuberack_lan_cidr]
  comment         = "Kuberack relayed site-to-site"
}

resource "routeros_interface_wireguard_peer" "kuberack_relay_stationary" {
  provider             = routeros.kuberack
  interface            = routeros_interface_wireguard.kuberack_relay.name
  name                 = "stationary-relay"
  public_key           = routeros_interface_wireguard.stationary_relay.public_key
  preshared_key        = routeros_wireguard_keys.relay_psk.keys[0].preshared
  allowed_address      = ["${local.relay_stationary_ip}/32", var.stationary_lan_cidr, "${local.outer_poenttoe_ip}/32"]
  endpoint_address     = var.poenttoe_endpoint
  endpoint_port        = "51822"
  persistent_keepalive = "25s"
  comment              = "Stationary relayed site-to-site via poenttoe"
}

resource "routeros_ip_route" "stationary_kuberack_relay" {
  provider      = routeros.stationary
  dst_address   = var.kuberack_lan_cidr
  gateway       = local.relay_kuberack_ip
  distance      = 175
  check_gateway = "ping"
  comment       = "CGNAT fallback route to Kuberack LAN via relayed WireGuard"
  depends_on    = [routeros_ip_address.stationary_relay]

  lifecycle {
    prevent_destroy = true
  }
}

resource "routeros_ip_route" "kuberack_stationary_relay" {
  provider      = routeros.kuberack
  dst_address   = var.stationary_lan_cidr
  gateway       = local.relay_stationary_ip
  distance      = 175
  check_gateway = "ping"
  comment       = "CGNAT fallback route to Stationary LAN via relayed WireGuard"
  depends_on    = [routeros_ip_address.kuberack_relay]

  lifecycle {
    prevent_destroy = true
  }
}

resource "routeros_ip_route" "kuberack_poenttoe_relay" {
  provider      = routeros.kuberack
  dst_address   = "${local.outer_poenttoe_ip}/32"
  gateway       = local.relay_stationary_ip
  distance      = 175
  check_gateway = "ping"
  comment       = "CGNAT fallback route to poenttoe via stationary relayed WireGuard"
  depends_on    = [routeros_ip_address.kuberack_relay]
}
