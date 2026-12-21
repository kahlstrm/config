# The cni variable as local-talos passes it to the cluster, and the pool nodes'
# orb-storage volumes. Renders real machine configurations offline: Google is mocked, the
# networking state and the image factory are given, and nothing that contacts
# a node runs.
mock_provider "google" {}

override_data {
  target = data.google_secret_manager_secret_version.local_talos
  values = {
    secret_data = jsonencode({
      disk_serials = { for node in ["w1_k8s", "w2_k8s", "w3_k8s"] : node => { system = "${node}-system", local_storage = "${node}-data", orb_storage = "${node}-data" } }
      pool_seccomp_profile = {
        defaultAction = "SCMP_ACT_ERRNO"
        syscalls      = [{ names = ["read"], action = "SCMP_ACT_ALLOW" }]
      }
    })
  }
}

override_data {
  target = data.terraform_remote_state.networking
  values = {
    outputs = {
      k8s_controlplanes = {
        "c1.k8s.kalski.xyz" = { ip = "10.10.10.11" }
        "c2.k8s.kalski.xyz" = { ip = "10.10.10.12" }
        "c3.k8s.kalski.xyz" = { ip = "10.10.10.13" }
      }
      k8s_workers = {
        "w1.k8s.kalski.xyz" = { ip = "10.10.10.21" }
        "w2.k8s.kalski.xyz" = { ip = "10.10.10.22" }
        "w3.k8s.kalski.xyz" = { ip = "10.10.10.23" }
      }
      cluster_network  = "10.10.10.0/24"
      k8s_api_vip      = "10.10.10.10"
      k8s_api_hostname = "api.k8s.kalski.xyz"
    }
  }
}

override_resource {
  target = talos_image_factory_schematic.worker
  values = { id = "schematic" }
}

override_data {
  target = data.talos_image_factory_urls.worker
  values = { urls = { installer = "factory.talos.dev/metal-installer/schematic:v1.14.6" } }
}

override_resource {
  target = talos_image_factory_schematic.kata_worker
  values = { id = "kata-schematic" }
}

override_data {
  target = data.talos_image_factory_urls.kata_worker
  values = { urls = { installer = "factory.talos.dev/metal-installer/kata-schematic:v1.14.6" } }
}

override_resource {
  target = module.cluster.talos_machine.controlplane
}

override_resource {
  target = module.cluster.talos_machine.worker
}

override_resource {
  target = module.cluster.talos_machine_bootstrap.this
}

override_resource {
  target = module.cluster.talos_cluster_kubeconfig.this
  values = { kubeconfig_raw = "kubeconfig" }
}

# A plain plan or apply, without -var cni=...: every node stays on Flannel and
# kube-proxy, and no control plane carries the Cilium manifest.
run "default_stays_on_flannel" {
  command = apply

  assert {
    condition = length(module.cluster.machine_configurations) == 6 && alltrue([
      for hostname, config in module.cluster.machine_configurations : can(yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster)
    ])
    error_message = "Every node's machine configuration must render and decode."
  }

  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      try(yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.network.cni.name, "flannel") == "flannel"
      && !try(yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.proxy.disabled, false)
      && !contains([for m in try(yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.inlineManifests, []) : m.name], "cilium")
    ])
    error_message = "Without -var cni=cilium, every node must keep Flannel and kube-proxy, and no control plane may carry the Cilium manifest."
  }
}

# w1 installs the plain worker image and declares no extra runtime handler; w2 and
# w3 install the Kata image with the kata-pool handlers, their configuration files
# and the label the RuntimeClasses select. Every worker keeps the containerd
# customization file, and only the pool nodes' (w2's and w3's) user volumes have project quotas and allow exec.
run "w3_orb_storage" {
  command = apply

  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode(try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.seccompProfiles, [])) == (
        contains(keys(local.pool_workers), hostname) ? jsonencode([{
          name  = "pool-v1.json"
          value = jsondecode(data.google_secret_manager_secret_version.local_talos.secret_data).pool_seccomp_profile
        }]) : "[]"
      )
    ])
    error_message = "Only pool workers must receive the complete private seccomp profile."
  }

  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode([
        yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.install.image,
        [for doc in split("\n---\n", nonsensitive(config)) : yamldecode(doc).name if try(yamldecode(doc).kind, "") == "CRICustomizationConfig"],
        sort([for f in try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.files, []) : f.path if startswith(f.path, "/var/etc/kata-pool") || f.path == "/etc/cri/conf.d/20-customization.part"]),
        { for key, value in try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.nodeLabels, {}) : key => value if endswith(key, "/kata") },
        ]) == jsonencode(hostname != "w1.k8s.kalski.xyz" ? [
        "factory.talos.dev/metal-installer/kata-schematic:v1.14.6",
        ["kata-pool", "kata-pool-reclaim", "kata-pool-m512"],
        ["/etc/cri/conf.d/20-customization.part", "/var/etc/kata-pool-m512/configuration.toml", "/var/etc/kata-pool-reclaim/configuration.toml", "/var/etc/kata-pool/configuration.toml"],
        { "infra.kalski.xyz/kata" = "true" },
      ] : ["factory.talos.dev/metal-installer/schematic:v1.14.6", [], ["/etc/cri/conf.d/20-customization.part"], {}])
      if startswith(hostname, "w")
    ])
    error_message = "w1 must install the plain worker image without a CRICustomizationConfig; w2 and w3 must install the Kata image with the kata-pool, kata-pool-reclaim and kata-pool-m512 handlers, their configuration files and only the shared Kata scheduling label, and every worker must keep the containerd customization file."
  }

  # Only the pool nodes' user volumes have project quotas and allow exec, and they keep their disk selector.
  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode([for doc in split("\n---\n", nonsensitive(config)) : [try(yamldecode(doc).filesystem.projectQuotaSupport, false), can(yamldecode(doc).provisioning.diskSelector.match), try(yamldecode(doc).mount.secure, true)] if try(yamldecode(doc).kind, "") == "UserVolumeConfig"]) == jsonencode([[hostname != "w1.k8s.kalski.xyz", true, hostname == "w1.k8s.kalski.xyz"]])
      if startswith(hostname, "w")
    ])
    error_message = "Each worker must have one user volume with its disk selector, and only w2's and w3's may have projectQuotaSupport and mount.secure false."
  }

  # Only w2's orb-storage disk is the volume group `pool`, with orb-storage on its 160GiB logical volume.
  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode([for doc in split("\n---\n", nonsensitive(config)) : [yamldecode(doc).kind, yamldecode(doc).name, try(yamldecode(doc).provisioning.maxSize, null)] if contains(["LVMVolumeGroupConfig", "LVMLogicalVolumeConfig"], try(yamldecode(doc).kind, ""))]) == jsonencode(hostname == "w2.k8s.kalski.xyz" ? [["LVMVolumeGroupConfig", "pool", null], ["LVMLogicalVolumeConfig", "orb-storage", "160GiB"]] : [])
    ])
    error_message = "Only w2 may have the LVM volume group pool, with orb-storage as a 160GiB logical volume."
  }

  # Only the pool nodes trim, weekly.
  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode([for doc in split("\n---\n", nonsensitive(config)) : try(yamldecode(doc).interval, "") if try(yamldecode(doc).kind, "") == "FilesystemTrimConfig"]) == jsonencode(contains(["w2.k8s.kalski.xyz", "w3.k8s.kalski.xyz"], hostname) ? ["168h0m0s"] : [])
    ])
    error_message = "Only w2 and w3 may have a FilesystemTrimConfig, with a 168h0m0s interval."
  }

  # Only the pool nodes' kubelets kill single processes on OOM, and the patch keeps their taint.
  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode([try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.kubelet.extraConfig.singleProcessOOMKill, null), length(try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.kubelet.extraConfig.registerWithTaints, []))]) == jsonencode(hostname != "w1.k8s.kalski.xyz" ? [true, 1] : [null, 0])
      if startswith(hostname, "w")
    ])
    error_message = "Only w2's and w3's kubelets may set singleProcessOOMKill, and both must keep their registerWithTaints."
  }

  # Only the Kata workers' kubelets turn off the gate that double counts RuntimeClass overhead.
  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      jsonencode(try(yamldecode(split("\n---\n", nonsensitive(config))[0]).machine.kubelet.extraConfig.featureGates.InPlacePodLevelResourcesVerticalScaling, null)) == jsonencode(contains(["w2.k8s.kalski.xyz", "w3.k8s.kalski.xyz"], hostname) ? false : null)
    ])
    error_message = "Only w2's and w3's kubelets may set the InPlacePodLevelResourcesVerticalScaling feature gate, to false."
  }
}

# What the cutover window applies with -var cni=cilium.
run "cilium_when_asked" {
  command = apply

  variables {
    cni = "cilium"
  }

  assert {
    condition = alltrue([
      for hostname, config in module.cluster.machine_configurations :
      yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.network.cni.name == "none" && yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.proxy.disabled
      && contains([for m in try(yamldecode(split("\n---\n", nonsensitive(config))[0]).cluster.inlineManifests, []) : m.name], "cilium") == startswith(hostname, "c")
    ])
    error_message = "With -var cni=cilium, every node must drop the Talos CNI and kube-proxy, and exactly the control planes carry the Cilium manifest."
  }
}

run "rejects_other_cnis" {
  command = plan

  variables {
    cni = "calico"
  }

  expect_failures = [var.cni]
}
