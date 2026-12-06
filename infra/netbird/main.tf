locals {
  routers = {
    zima  = { metric = 100, role = "primary" }
    pannu = { metric = 200, role = "failover" }
  }
}

resource "netbird_account_settings" "default" {
  peer_login_expiration_enabled       = true
  peer_login_expiration               = 2592000 # 30 days
  peer_inactivity_expiration_enabled  = true
  peer_inactivity_expiration          = 2592000 # 30 days
  groups_propagation_enabled          = true
  regular_users_view_blocked          = true
  routing_peer_dns_resolution_enabled = false
}

resource "netbird_group" "router" {
  for_each = local.routers
  name     = each.key
}

# Single-use, 24h-expiring setup keys; re-issue with `terraform apply -replace='netbird_setup_key.router["<host>"]'`.
resource "netbird_setup_key" "router" {
  for_each       = local.routers
  name           = "${each.key}-router"
  type           = "one-off"
  expiry_seconds = 86400
  ephemeral      = false
  auto_groups    = [netbird_group.router[each.key].id]
}
