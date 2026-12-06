variable "account_id" {
  description = "Cloudflare account ID"
  type        = string
}

variable "zone_id" {
  description = "Cloudflare zone ID to scope all minted tokens to"
  type        = string
}

variable "zone_read_permission_id" {
  description = "Cloudflare permission group ID for Zone Read"
  type        = string
}

variable "dns_write_permission_id" {
  description = "Cloudflare permission group ID for DNS Write"
  type        = string
}

variable "poenttoe_ipv4" {
  description = "Public IPv4 address of poenttoe (pinned as /32)"
  type        = string
}

variable "poenttoe_ipv6" {
  description = "Public IPv6 address of poenttoe (pinned as /128)"
  type        = string
}
