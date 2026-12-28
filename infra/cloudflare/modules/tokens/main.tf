locals {
  dns_tokens = {
    poenttoe = {
      name = "acme-poenttoe"
      request_ip_in = [
        "${var.poenttoe_ipv4}/32",
        "${var.poenttoe_ipv6}/128",
      ]
    }
    zima = {
      name          = "acme-zima"
      request_ip_in = null
    }
    pannu = {
      name          = "acme-pannu"
      request_ip_in = null
    }
    ha = {
      name          = "acme-ha"
      request_ip_in = null
    }
    local-kubernetes = {
      name          = "acme-local-kubernetes"
      request_ip_in = null
    }
    local-networking = {
      name          = "acme-local-networking"
      request_ip_in = null
    }
    hetzner-infra = {
      name          = "dns-hetzner-infra"
      request_ip_in = null
    }
  }
}

resource "cloudflare_account_token" "dns" {
  for_each = local.dns_tokens

  account_id = var.account_id
  name       = each.value.name
  status     = "active"

  policies = [
    {
      effect = "allow"
      permission_groups = [
        { id = var.zone_read_permission_id },
        { id = var.dns_write_permission_id },
      ]
      resources = jsonencode({
        "com.cloudflare.api.account.zone.${var.zone_id}" = "*"
      })
    }
  ]

  condition = each.value.request_ip_in != null ? {
    request_ip = {
      in = each.value.request_ip_in
    }
  } : null

  lifecycle {
    create_before_destroy = true
  }
}
