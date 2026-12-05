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
