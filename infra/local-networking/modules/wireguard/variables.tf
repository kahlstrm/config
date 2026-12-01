variable "stationary_lan_cidr" {
  description = "Stationary LAN CIDR"
  type        = string
}

variable "kuberack_lan_cidr" {
  description = "Kuberack LAN CIDR"
  type        = string
}

variable "stationary_wan_interface" {
  description = "Stationary physical WAN interface name (e.g. ether8)"
  type        = string
}

variable "stationary_input_drop_rule_id" {
  description = "RouterOS firewall filter ID of stationary's input drop-not-LAN rule"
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
  description = "Public hostname or IP of stationary for direct kuberack->stationary WireGuard (null to skip direct endpoint)"
  type        = string
  default     = null
}

variable "breakglass_public_key" {
  description = "Optional static break-glass admin WireGuard public key"
  type        = string
  default     = null
}
