data "cloudflare_zone" "kalski_xyz" {
  filter = {
    name = "kalski.xyz"
  }
}

resource "cloudflare_dns_record" "headscale_a" {
  zone_id = data.cloudflare_zone.kalski_xyz.id
  name    = "head"
  content = hcloud_server.poenttoe.ipv4_address
  type    = "A"
  proxied = false
  ttl     = 300
}

resource "cloudflare_dns_record" "headscale_aaaa" {
  zone_id = data.cloudflare_zone.kalski_xyz.id
  name    = "head"
  content = hcloud_server.poenttoe.ipv6_address
  type    = "AAAA"
  proxied = false
  ttl     = 300
}

resource "cloudflare_dns_record" "netbird_a" {
  zone_id = data.cloudflare_zone.kalski_xyz.id
  name    = "netbird"
  content = hcloud_server.poenttoe.ipv4_address
  type    = "A"
  proxied = false
  ttl     = 300
}

resource "cloudflare_dns_record" "netbird_aaaa" {
  zone_id = data.cloudflare_zone.kalski_xyz.id
  name    = "netbird"
  content = hcloud_server.poenttoe.ipv6_address
  type    = "AAAA"
  proxied = false
  ttl     = 300
}

# Public A record exists solely for Caddy TLS-ALPN-01 ACME on poenttoe (no AAAA so
# RouterOS split-horizon static A override never leaks an upstream AAAA to LAN clients);
# HTTP returns 403 outside wg-outer, and LAN DNS resolves netbird-admin.kalski.xyz to 10.255.254.2.
resource "cloudflare_dns_record" "netbird_admin_a" {
  zone_id = data.cloudflare_zone.kalski_xyz.id
  name    = "netbird-admin"
  content = hcloud_server.poenttoe.ipv4_address
  type    = "A"
  proxied = false
  ttl     = 300
}