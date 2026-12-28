mock_provider "cloudflare" {}

variables {
  account_id              = "account-test-id"
  zone_id                 = "zone-kalski-xyz-id"
  zone_read_permission_id = "perm-zone-read"
  dns_write_permission_id = "perm-dns-write"
  poenttoe_ipv4           = "203.0.113.10"
  poenttoe_ipv6           = "2001:db8::1"
}

run "mints_seven_zone_scoped_tokens_with_poenttoe_ip_pin" {
  command = plan

  assert {
    condition     = length(cloudflare_account_token.dns) == 7
    error_message = "Expected 7 Cloudflare Account API Tokens (poenttoe, zima, pannu, ha, local-kubernetes, local-networking, hetzner-infra)."
  }

  assert {
    condition = alltrue([
      for k, tok in cloudflare_account_token.dns :
      tok.account_id == "account-test-id" &&
      length(tok.policies) == 1 &&
      tok.policies[0].effect == "allow" &&
      tok.policies[0].resources == jsonencode({ "com.cloudflare.api.account.zone.zone-kalski-xyz-id" = "*" }) &&
      toset([for pg in tok.policies[0].permission_groups : pg.id]) == toset(["perm-zone-read", "perm-dns-write"])
    ])
    error_message = "Every token must be scoped to kalski.xyz with Zone Read and DNS Write permissions."
  }

  assert {
    condition     = toset(cloudflare_account_token.dns["poenttoe"].condition.request_ip.in) == toset(["203.0.113.10/32", "2001:db8::1/128"])
    error_message = "poenttoe token must be IP-pinned to its Hetzner IPv4/32 and IPv6/128."
  }

  assert {
    condition = alltrue([
      for k in ["zima", "pannu", "ha", "local-kubernetes", "local-networking", "hetzner-infra"] :
      cloudflare_account_token.dns[k].condition == null
    ])
    error_message = "Non-poenttoe tokens must not have IP pinning conditions."
  }
}
