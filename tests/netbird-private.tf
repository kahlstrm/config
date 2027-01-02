variable "sonarr_group" { type = string }

module "services" {
  source = "./infra/netbird/private-services"
  hosts = {
    zima = { cluster = "alpha.example.test", address = "10.1.1.61" }
  }
  group_ids = { sonarr = var.sonarr_group }
}


data "netbird_reverse_proxy_service" "sonarr" {
  id = module.services.service_ids["sonarr"]
}

output "sonarr_host" {
  value = data.netbird_reverse_proxy_service.sonarr.domain
  precondition {
    condition = (
      data.netbird_reverse_proxy_service.sonarr.private &&
      toset(data.netbird_reverse_proxy_service.sonarr.access_groups) == toset([var.sonarr_group]) &&
      data.netbird_reverse_proxy_service.sonarr.targets[0].options.direct_upstream
    )
    error_message = "The running service must use the private group and direct upstream."
  }
}
