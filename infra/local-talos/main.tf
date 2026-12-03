locals {
  cluster_name = "klusse"

  versions = jsondecode(file("${path.module}/versions.json"))
  # Machine configuration contract from cluster creation; OS upgrades change only installer images.
  talos_config_version = "v1.11.5"

  # The provider upgrades a node when its running Talos version differs from the image tag.
  rpi5_installer_image   = "ghcr.io/kahlstrm/talos-installer-rpi5:${local.versions.talos}"
  worker_installer_image = data.talos_image_factory_urls.worker.urls.installer
  # w2 and w3: the worker image plus Kata Containers.
  kata_worker_installer_image = data.talos_image_factory_urls.kata_worker.urls.installer

  control_planes = {
    for hostname in ["c1.k8s.kalski.xyz", "c2.k8s.kalski.xyz", "c3.k8s.kalski.xyz"] : hostname => {
      ip            = local.k8s_controlplanes[hostname].ip
      install_disk  = "/dev/nvme0n1"
      install_image = local.rpi5_installer_image
      patches       = [file("${path.module}/patches/rpi5-ethernet-offloads.yaml")]
    }
  }

  # Disks are named by serial: NVMe device names follow probe order and have
  # shifted on both workers. Every new node sets install_disk_serial; see
  # README.md#install-disks. The serials are in the layer's Secret Manager secret.
  workers = {
    "w1.k8s.kalski.xyz" = {
      ip                  = local.k8s_workers["w1.k8s.kalski.xyz"].ip
      install_disk_serial = local.disk_serials["w1_k8s"]["system"]
      install_image       = local.worker_installer_image
      patches = [
        # For the local-nvme StorageClass.
        templatefile("${path.module}/templates/user-volume.yaml.tmpl", { name = "local-storage", disk_serial = local.disk_serials["w1_k8s"]["local_storage"] }),
      ]
    }
    "w2.k8s.kalski.xyz" = {
      ip                  = local.k8s_workers["w2.k8s.kalski.xyz"].ip
      install_disk_serial = local.disk_serials["w2_k8s"]["system"]
      install_image       = local.kata_worker_installer_image
      patches = concat([
        # For the local-nvme StorageClass.
        templatefile("${path.module}/templates/user-volume.yaml.tmpl", { name = "local-storage", disk_serial = local.disk_serials["w2_k8s"]["local_storage"] }),
        ], local.kata_patches, [
        file("${path.module}/patches/kata-bench-worker.yaml"),
        # Huge pages for one kata-pool-hp guest; overrides openebs-worker.yaml's count.
        yamlencode({ machine = { sysctls = { "vm.nr_hugepages" = "5632" } } }),
        yamlencode({ machine = { files = [
          for name in ["kata-pool-meta", "kata-pool-hp"] : {
            op          = "create"
            path        = "/var/etc/${name}/configuration.toml"
            permissions = 420 # 0o644
            content     = file("${path.module}/kata/${name}.configuration.toml")
          }
        ] } }),
      ])
    }
    # Minisforum MS-01, i5-12600H: a dedicated orb node. Commissioning wipes both
    # disks; see docs/runbooks/minisforum-talos-worker.md.
    "w3.k8s.kalski.xyz" = {
      ip                  = local.k8s_workers["w3.k8s.kalski.xyz"].ip
      install_disk_serial = local.disk_serials["w3_k8s"]["system"]
      install_image       = local.kata_worker_installer_image
      wipe_disk_serials   = [local.disk_serials["w3_k8s"]["system"], local.disk_serials["w3_k8s"]["orb_storage"]]
      patches = concat([
        file("${path.module}/patches/orb-dedicated-worker.yaml"),
        # CI writes and deletes tens of GB a day here.
        file("${path.module}/patches/filesystem-trim.yaml"),
        file("${path.module}/patches/single-process-oom-worker.yaml"),
        ], local.kata_patches, [
        # For orb thread disks, with XFS project quotas.
        yamlencode(merge(
          yamldecode(templatefile("${path.module}/templates/user-volume.yaml.tmpl", { name = "orb-storage", disk_serial = local.disk_serials["w3_k8s"]["orb_storage"] })),
          yamldecode(file("${path.module}/templates/project-quota.yaml")),
          # Without noexec, so nested containers can run from this volume.
          { mount = { secure = false } },
        )),
      ])
    }
  }

  # Kata's runtime handlers, their configuration files and the label their RuntimeClasses select,
  # and the kubelet gate that makes their RuntimeClass overhead count once.
  kata_patches = [
    file("${path.module}/patches/kata-pool-worker.yaml"),
    file("${path.module}/patches/pod-overhead-once-worker.yaml"),
    yamlencode({ machine = {
      nodeLabels = { "infra.kalski.xyz/kata" = "true" }
      files = [
        for name in ["kata-pool", "kata-pool-reclaim", "kata-pool-m512"] : {
          op          = "create"
          path        = "/var/etc/${name}/configuration.toml"
          permissions = 420 # 0o644
          content     = file("${path.module}/kata/${name}.configuration.toml")
        }
      ]
    } }),
  ]

  controlplane_patches = [
    file("${path.module}/patches/openebs-controlplane.yaml"),
    file("${path.module}/patches/metrics-controlplane.yaml"),
    templatefile("${path.module}/templates/api-vip.yaml.tmpl", { vip = local.k8s_api_vip }),
    templatefile("${path.module}/templates/service-account-issuer.yaml.tmpl", {
      issuer = local.service_account_issuer
    }),
    local.flux_bootstrap_patch,
  ]

  worker_patches = [
    file("${path.module}/patches/openebs-worker.yaml"),
    file("${path.module}/patches/metrics-worker.yaml"),
    file("${path.module}/patches/containerd-worker.yaml"),
    file("${path.module}/patches/userns-worker.yaml"),
  ]
}

resource "talos_image_factory_schematic" "worker" {
  schematic = yamlencode({ customization = {} })
}

data "talos_image_factory_urls" "worker" {
  talos_version = local.versions.talos
  schematic_id  = talos_image_factory_schematic.worker.id
  platform      = "metal"
}

resource "talos_image_factory_schematic" "kata_worker" {
  schematic = file("${path.module}/schematics/kata-worker.yaml")
}

data "talos_image_factory_urls" "kata_worker" {
  talos_version = local.versions.talos
  schematic_id  = talos_image_factory_schematic.kata_worker.id
  platform      = "metal"
}

# Workers with a GPU add patches/nvidia-worker.yaml to their patches.
module "cluster" {
  source = "../modules/talos-cluster"

  cluster_name         = local.cluster_name
  cluster_endpoint     = local.cluster_endpoint
  talos_config_version = local.talos_config_version
  kubernetes_version   = local.versions.kubernetes
  bootstrap_node       = "c1.k8s.kalski.xyz"
  control_planes       = local.control_planes
  workers              = local.workers
  cni                  = var.cni
  cilium_manifest      = file("${path.module}/manifests/cilium.yaml")
  controlplane_patches = local.controlplane_patches
  worker_patches       = local.worker_patches
}
