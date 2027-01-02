# Each slot is an independent registration. Keep the previous slot until
# the replacement has registered and served an authenticated request.
variable "registrations" {
  type = map(set(string))
  validation {
    condition = alltrue(flatten([
      for host, slots in var.registrations : [
        for slot in slots : can(regex("^[a-z0-9][a-z0-9-]*$", host)) && can(regex("^[a-z0-9][a-z0-9-]*$", slot))
      ]
    ]))
    error_message = "Use lowercase host and slot names with digits or hyphens."
  }
}

resource "netbird_reverse_proxy_token" "host" {
  for_each = toset(flatten([
    for host, slots in var.registrations : [for slot in slots : "${host}.${slot}"]
  ]))
  name = each.key
}

output "proxy_tokens" {
  sensitive = true
  value = {
    for host, slots in var.registrations : host => {
      for slot in slots : slot => netbird_reverse_proxy_token.host["${host}.${slot}"].token
    }
  }
}

output "ids" {
  value = { for key, token in netbird_reverse_proxy_token.host : key => token.id }
}
