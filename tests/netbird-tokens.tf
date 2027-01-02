variable "registrations" { type = map(set(string)) }

module "registrations" {
  source        = "./proxy-tokens"
  registrations = var.registrations
}

output "proxy_tokens" {
  sensitive = true
  value     = module.registrations.proxy_tokens
}

output "ids" {
  value = module.registrations.ids
}
