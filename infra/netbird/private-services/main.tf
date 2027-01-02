# The caller supplies addresses and group IDs for the current environment.
variable "hosts" {
  type = map(object({
    cluster = string
    address = string
  }))
}

variable "group_ids" {
  type = map(string)
}

locals {
  inventory = jsondecode(file("${path.module}/../../../inventory/services.json"))
}

resource "netbird_reverse_proxy_service" "private" {
  for_each = local.inventory

  name          = each.key
  domain        = "${each.key}.${var.hosts[each.value.host].cluster}"
  mode          = "http"
  enabled       = true
  private       = true
  auth          = {}
  access_groups = [for name in each.value.access.groups : var.group_ids[name]]

  targets = [{
    target_type = "cluster"
    target_id   = var.hosts[each.value.host].cluster
    host        = var.hosts[each.value.host].address
    port        = each.value.port
    protocol    = "http"
    enabled     = true
    options     = { direct_upstream = true }
  }]

  lifecycle {
    precondition {
      condition     = each.value.access.auth == "netbird" && length(each.value.access.groups) > 0
      error_message = "Private services require NetBird authentication and at least one group."
    }
  }
}

output "service_ids" {
  value = { for name, service in netbird_reverse_proxy_service.private : name => service.id }
}
