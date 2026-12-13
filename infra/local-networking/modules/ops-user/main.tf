# Keep the existing per-port scripts at their original Terraform addresses.
terraform {
  required_providers {
    routeros = {
      source = "terraform-routeros/routeros"
    }
  }
}

resource "routeros_system_script" "poe_cycle" {
  for_each = toset(var.poe_cycle_ports)
  name     = "ops-poe-cycle-${each.value}"
  # power-cycle needs only `test`: on kuberack, read,write was refused ("not enough permissions")
  # and test alone worked. The fixed source bounds what the policy allows.
  policy                   = ["test"]
  dont_require_permissions = true
  source                   = "/interface ethernet poe power-cycle ${each.value} duration=${var.off_duration}"
  comment                  = "Power-cycle PoE port ${each.value} for ${var.off_duration}; run by ops"
}
