# Wipes a Talos node's disks, picked by serial, through the maintenance API
# before the node is first configured. A user volume only takes free space, so
# a data disk that still holds old partitions never provisions, and old boot
# partitions can make the firmware boot them instead of Talos.
#
# Talos serves --insecure calls only in maintenance mode, so a rerun against a
# configured node fails before it wipes anything. The apply needs talosctl and
# jq on PATH. terraform test runs provisioners even on overridden resources, so
# tests override this whole module.

variable "node" {
  description = "Address of the node in maintenance mode."
  type        = string
}

variable "serials" {
  description = "Serials of the disks to wipe; each must match exactly one disk."
  type        = list(string)
}

resource "terraform_data" "this" {
  input = { node = var.node, serials = var.serials }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = { NODE = var.node, SERIALS = join(" ", var.serials) }
    command     = <<-EOT
      set -euo pipefail
      disks=$(talosctl get disks --insecure -n "$NODE" -o json | jq -s .)
      volumes=$(talosctl get discoveredvolumes --insecure -n "$NODE" -o json | jq -s .)
      # Resolve every serial and partition before wiping anything. Each partition
      # is wiped before its disk: wiping only the disk clears the partition table
      # but leaves the filesystem signatures inside, and a logical volume that
      # later starts at the same offset fails to create on them.
      targets=()
      for serial in $SERIALS; do
        disk=$(jq -er --arg serial "$serial" '[.[] | select(.spec.serial == $serial) | .metadata.id] | if length == 1 then .[0] else error("serial \($serial) matches \(length) disks") end' <<<"$disks")
        targets+=($(jq -r --arg disk "$disk" '.[] | select(.spec.type == "partition" and .spec.parent == $disk) | .spec.dev_path | split("/") | last' <<<"$volumes") "$disk")
      done
      for target in "$${targets[@]}"; do
        echo "wiping $target on $NODE"
        talosctl wipe disk "$target" --insecure -n "$NODE"
      done
    EOT
  }
}
