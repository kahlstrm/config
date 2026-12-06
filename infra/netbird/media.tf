resource "netbird_group" "media" {
  name = "media"
}

resource "netbird_policy" "media_zima_https" {
  name        = "media-zima-https"
  description = "Allow media users HTTPS access to zima only"
  enabled     = true

  rule {
    name          = "zima-https-443"
    enabled       = true
    action        = "accept"
    protocol      = "tcp"
    ports         = ["443"]
    bidirectional = false
    sources       = [netbird_group.media.id]
    destinations  = [netbird_group.router["zima"].id]
  }
}

resource "netbird_policy" "media_pannu_ark" {
  name        = "media-pannu-ark"
  description = "Allow media users ARK UDP game port on pannu"
  enabled     = true

  rule {
    name          = "pannu-ark-udp"
    enabled       = true
    action        = "accept"
    protocol      = "udp"
    ports         = ["7777"]
    bidirectional = false
    sources       = [netbird_group.media.id]
    destinations  = [netbird_group.router["pannu"].id]
  }
}

resource "netbird_policy" "media_pannu_rcon" {
  name        = "media-pannu-rcon"
  description = "Allow media users RCON TCP port on pannu"
  enabled     = true

  rule {
    name          = "pannu-rcon-tcp"
    enabled       = true
    action        = "accept"
    protocol      = "tcp"
    ports         = ["27020"]
    bidirectional = false
    sources       = [netbird_group.media.id]
    destinations  = [netbird_group.router["pannu"].id]
  }
}

# Split DNS for media peers only: *.zima.kalski.xyz -> zima's NetBird peer name, resolved
# by the NetBird client's local resolver, so the public *.zima.kalski.xyz cert stays valid.
variable "zima_dns_label" {
  description = "NetBird DNS label of the zima peer (derived from its hostname)"
  type        = string
  default     = "zima"
}

locals {
  peer_dns_domain = coalesce(netbird_account_settings.default.dns_domain, "netbird.selfhosted")
  zima_peer_fqdn  = "${var.zima_dns_label}.${local.peer_dns_domain}"
}

resource "netbird_dns_zone" "zima_media" {
  name                = "zima-media"
  domain              = "zima.kalski.xyz"
  distribution_groups = [netbird_group.media.id]
  enabled             = true
}

resource "netbird_dns_record" "zima_media_wildcard" {
  zone_id = netbird_dns_zone.zima_media.id
  name    = "*.zima.kalski.xyz"
  type    = "CNAME"
  content = local.zima_peer_fqdn
  ttl     = 300
}

# The CNAME above follows zima's DNS label, which NetBird derives from the hostname and
# suffixes on collision (e.g. a stale peer left behind by a re-enrollment). These checks
# warn on plan/apply until exactly one zima peer exists and it holds the expected label.
check "zima_single_peer" {
  data "netbird_peers" "zima" {
    groups = [netbird_group.router["zima"].id]
  }

  assert {
    condition     = try(length(data.netbird_peers.zima.ids), 0) == 1
    error_message = "Expected exactly one peer in the zima group; delete stale zima peers so split DNS targets the live one."
  }
}

check "zima_dns_label" {
  data "netbird_peers" "zima_labelled" {
    groups    = [netbird_group.router["zima"].id]
    dns_label = local.zima_peer_fqdn # the API reports dns_label as the full peer FQDN
  }

  assert {
    condition     = try(length(data.netbird_peers.zima_labelled.ids), 0) == 1
    error_message = "No zima peer resolves as '${local.zima_peer_fqdn}'; fix the hostname or set zima_dns_label to its actual label."
  }
}
