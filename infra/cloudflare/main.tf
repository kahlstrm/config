data "cloudflare_zone" "kalski_xyz" {
  filter = {
    name = "kalski.xyz"
  }
}

data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = data.cloudflare_zone.kalski_xyz.account.id
  scope      = "com.cloudflare.api.account.zone"
}

locals {
  zone_permissions = {
    for perm in data.cloudflare_account_api_token_permission_groups_list.all.result :
    perm.name => perm.id
    if contains(perm.scopes, "com.cloudflare.api.account.zone")
  }
}

module "tokens" {
  source = "./modules/tokens"

  account_id              = data.cloudflare_zone.kalski_xyz.account.id
  zone_id                 = data.cloudflare_zone.kalski_xyz.id
  zone_read_permission_id = local.zone_permissions["Zone Read"]
  dns_write_permission_id = local.zone_permissions["DNS Write"]
  poenttoe_ipv4           = local.poenttoe_ipv4
  poenttoe_ipv6           = local.poenttoe_ipv6
}
