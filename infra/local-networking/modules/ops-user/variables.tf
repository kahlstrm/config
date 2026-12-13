variable "poe_cycle_ports" {
  description = "PoE-out ports with one power-cycle script per port."
  type        = list(string)
}

variable "off_duration" {
  description = "How long each power cycle keeps the port unpowered."
  type        = string
  default     = "10s"
}
