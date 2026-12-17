locals {
  routers = {
    zima  = { metric = 100, role = "primary" }
    pannu = { metric = 200, role = "failover" }
  }
}

data "netbird_group" "all" {
  name = "All"
}

data "netbird_policy" "default" {
  name = "Default"
}

import {
  to = netbird_policy.default
  id = data.netbird_policy.default.id
}

# Import and disable NetBird's built-in allow-all policy so only explicit policies grant access.
resource "netbird_policy" "default" {
  name        = "Default"
  description = "Disabled built-in NetBird default allow-all policy"
  enabled     = false

  rule {
    name          = "Default"
    description   = "Disabled built-in NetBird default allow-all rule"
    enabled       = false
    action        = "accept"
    protocol      = "all"
    bidirectional = true
    sources       = [data.netbird_group.all.id]
    destinations  = [data.netbird_group.all.id]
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
  user_approval_required              = true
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
