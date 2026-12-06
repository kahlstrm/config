data "terraform_remote_state" "hetzner" {
  backend = "gcs"
  config = {
    bucket = "terraform-state-1751317459"
    prefix = "hetzner-infra"
  }
}

locals {
  poenttoe_ipv4 = data.terraform_remote_state.hetzner.outputs.server_ipv4
  poenttoe_ipv6 = data.terraform_remote_state.hetzner.outputs.server_ipv6
}
