variable "stationary_lan_cidr" {
  description = "Stationary LAN CIDR"
  type        = string
}

variable "kuberack_lan_cidr" {
  description = "Kuberack LAN CIDR"
  type        = string
}

variable "poenttoe_endpoint" {
  description = "Public hostname or IP of poenttoe for wg-outer and wg-relay"
  type        = string
}

variable "poenttoe_outer_public_key" {
  description = "WireGuard public key of poenttoe's wg-outer interface (null until poenttoe generates it)"
  type        = string
  default     = null
}

variable "stationary_endpoint" {
  description = "Optional override for stationary's public hostname or IP (defaults to MikroTik IP Cloud DDNS)"
  type        = string
  default     = null
}
