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
  content = "${var.zima_dns_label}.${local.peer_dns_domain}"
  ttl     = 300
}
