locals {
  admin_networks = {
    stationary-lan = { cidr = "10.1.1.0/24", skip_auto_apply = false }
    kuberack-lan   = { cidr = "10.10.10.0/24", skip_auto_apply = false }
    wg-outer       = { cidr = "10.255.254.0/30", skip_auto_apply = false }
    homelab-exit   = { cidr = "0.0.0.0/0", skip_auto_apply = true }
  }

  admin_routes = merge([
    for net_name, net in local.admin_networks : {
      for router_name, router in local.routers :
      "${net_name}-${router_name}" => {
        network_id      = net_name
        network         = net.cidr
        skip_auto_apply = net.skip_auto_apply
        router          = router_name
        metric          = router.metric
        description     = "${net_name} via ${router_name} (${router.role})"
      }
    }
  ]...)
}

resource "netbird_group" "admin" {
  name = "admin"
}

resource "netbird_group" "admin_routes" {
  name = "admin-routes"
}

resource "netbird_dns_settings" "default" {
  disabled_management_groups = []
}

resource "netbird_nameserver_group" "admin_kalski" {
  name                   = "homelab-kalski-xyz"
  description            = "Split DNS for *.kalski.xyz via stationary and kuberack routers"
  enabled                = true
  primary                = false
  domains                = ["kalski.xyz"]
  search_domains_enabled = false
  groups                 = [netbird_group.admin.id]

  nameservers = [
    {
      ip      = "10.1.1.1"
      ns_type = "udp"
      port    = 53
    },
    {
      ip      = "10.10.10.1"
      ns_type = "udp"
      port    = 53
    },
  ]
}

resource "netbird_route" "admin" {
  for_each              = local.admin_routes
  network_id            = each.value.network_id
  description           = each.value.description
  network               = each.value.network
  peer_groups           = [netbird_group.router[each.value.router].id]
  groups                = [netbird_group.admin.id]
  access_control_groups = [netbird_group.admin_routes.id]
  metric                = each.value.metric
  masquerade            = true
  skip_auto_apply       = each.value.skip_auto_apply
  enabled               = true
}

resource "netbird_posture_check" "admin_client_version" {
  name        = "admin-min-netbird-version"
  description = "Require recent NetBird client version for admin access"

  netbird_version_check {
    min_version = "0.60.0"
  }
}

resource "netbird_policy" "admin_access" {
  name                  = "admin-access"
  description           = "Allow admin peers to reach routers, LAN/exit routes, and each other"
  enabled               = true
  source_posture_checks = [netbird_posture_check.admin_client_version.id]

  rule {
    name          = "admin-full-access"
    enabled       = true
    action        = "accept"
    protocol      = "all"
    bidirectional = false
    sources       = [netbird_group.admin.id]
    destinations = [
      netbird_group.admin.id,
      netbird_group.router["zima"].id,
      netbird_group.router["pannu"].id,
      netbird_group.admin_routes.id,
    ]
  }
}
