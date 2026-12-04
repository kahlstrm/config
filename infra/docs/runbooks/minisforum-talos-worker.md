# Commission a Minisforum Talos worker

Firmware preparation and Talos maintenance-mode inspection are non-destructive.
Installation runs only through Terraform: `local-networking` gives the machine
its address and name, and a targeted `local-talos` apply sends the machine
configuration and installs Talos. If a disk needs cleanup, a maintainer uses
`talosctl` in maintenance mode before the apply and only on approved disks.

Use the firmware and menu names of the exact model and CPU; never flash one
model's firmware on another.

## Firmware

- `Delete` during POST opens firmware setup, `F7` the one-time boot menu.
  Repeat the key from reset. A black screen or a brief loss of HDMI during POST
  doesn't mean the machine is off.
- Record the BIOS version and build date from **Main**. Compare with the
  [Minisforum support page](https://www.minisforum.com/pages/product-info) for
  the exact model and CPU series. The MS-A2 Ryzen 7000 (DRG) and Ryzen 9000
  (FRG) packages are not interchangeable. Treat an update as separate from
  recovery and flash only with maintainer approval. Use the official package
  and check its published checksums. If the package has no UEFI shell, boot a
  trusted one from a FAT32 image. Never reset, remove power or media, or send
  input while flashing.
- Record the existing settings, run **Save & Exit → Load Optimized Defaults**,
  then apply the settings below. Save, reboot, and check the saved values.
- The firmware must boot the Talos factory image; if it refuses the image's
  signature, adjust the boot security settings accordingly.

### MS-01 (Intel)

| Setting | Menu path | Value | Why |
| --- | --- | --- | --- |
| Restore On AC Power Loss | Advanced → ACPI settings | Always On | The node comes back unattended after a power cut |
| Boot performance mode | Advanced → CPU Configuration | Max Battery | Low power before the OS; Talos manages runtime frequency |
| SSD and I226 NIC ASPM | Advanced → Onboard Devices → SA-PCIE and PCH-PCIE PORT | L0sL1 or Auto | Link power saving |
| HD Audio | Advanced → Onboard Devices settings | Disabled | Unused |

- Leave enabled, as the defaults have them: virtualization (VMX/VT-x and
  VT-d), Hyper-Threading, all P- and E-cores, EIST, Speed Shift, C-states,
  Turbo and Wake on LAN. Deep S5 stays disabled. Don't set fixed
  ratios, memory speed or power limits.
- SR-IOV, the package C-state limit and native PCIe power management stay at
  the firmware's defaults; the menus may not offer them. Slot and X710 ASPM may
  be greyed out at Disabled.
- Boot order: the system disk stays first. Boot the ISO once from the one-time
  boot menu instead of reordering.

### MS-A2 (AMD)

These paths are from the [MS-A2 menu reference](https://thedxt.ca/2025/07/minisforum-ms-a2-bios-options/);
available controls may vary by firmware. The paths in the table start under
**Advanced**.

| Setting | Menu path | Value |
| --- | --- | --- |
| SVM Enable (CPU virtualization) | AMD CBS → CPU Common Options | Enabled; leave SVM Lock at its default |
| IOMMU (AMD-Vi) | AMD CBS → NBIO Common Options | Enabled |
| Global C-state Control and Core Performance Boost | AMD CBS → CPU Common Options | Auto, not Disabled |
| PSS Support | CPU Configuration | Enabled |
| Ac Loss Control | AMD CBS → FCH Common Options → Ac Power Loss Options | Always On |
| Wake Up on Lan and ERP | ACPI setting | Wake Up on Lan enabled; ERP disabled to preserve standby wake |
| NB Azalia (onboard audio) | AMD CBS → NBIO Common Options → Audio Configuration | Disabled if unused |
| SSD and NIC ASPM | Onboard Devices Settings → PCI-E Port | Set each applicable, editable `ASPM Mode(Dev/Func)` to Auto; leave the port-enablement controls alone |

- If present, leave **AMD CBS → CPU Common Options → Thread Enablement →
  SMT Control** at Auto. Leave CPPC enabled or at Auto if exposed; PSS Support
  is not a CPPC switch. On the running node, check that both hardware threads
  per core are visible and that CPU frequency scaling works.
- There is no documented equivalent to the MS-01's pre-OS Max Battery mode.
  Leave **PowerLimit Setting** (under **Advanced** or **ACPI setting**) at
  its default (Balance Mode where offered). Silent Mode changes the runtime
  power limit, not just pre-OS behavior. Do not force PCIe link states; check
  that the SSDs and active NIC remain stable with ASPM on
  Auto. If using an X710 port for wake, also check its per-port **Wake On
  LAN** under **Addons → X710 → NIC Configuration** and test the connected port
  during a maintenance window.
- Keep UEFI boot. Under **Boot**, put **NVME** first, then **CD/DVD** (for KVM
  virtual optical media) and **USB Device**. Select the installed Talos boot
  entry in **UEFI NVME Drive BBS Priorities** if present. If the EFI partition
  is missing, the Talos entry may not reappear until reinstall. Mount the ISO
  before saving and exiting, then select the UEFI removable-media entry with
  **F7** for this boot only. If the standard ISO is rejected, the control is
  under **Security → Secure Boot**; use the approved boot policy for the
  image without clearing keys or switching to legacy boot.
- A firmware update can reset these settings. Check what the running node
  exposes before rebooting into Setup: AMD-Vi and IOMMU groups in
  `talosctl dmesg`; `amd-pstate-epp` as the `scaling_driver` under
  `/sys/devices/system/cpu/cpufreq/policy0` (CPPC); magic-packet wake in
  `talosctl get ethernetstatus`; HD Audio controllers in
  `talosctl get pcidevices` (present means onboard audio is still enabled);
  and the ASPM Control bits of each SSD and NIC's PCIe Link Control register
  (with the kernel's `default` ASPM policy, they reflect the firmware setting).
- After the latest firmware update, SVM, SMT, IOMMU, CPPC, Wake-on-LAN, Secure
  Boot, AC loss recovery and boot order were confirmed. Onboard audio (still
  enabled) and SSD and NIC ASPM (disabled on every link) have not yet been
  rechecked in Setup. Cordon and drain the node before that reboot. In
  **AMD CBS**, change one menu at a time and save; if a CBS or NBIO submenu
  stops responding, power-cycle and reopen Setup with repeated `Delete`
  instead of waiting at the frozen screen.

## Talos maintenance inspection

Boot the workers' factory `metal-amd64.iso` for the Talos version in
`local-talos/versions.json` from the one-time boot menu. The ISO alone installs
nothing.

With the node's maintenance-mode address in `NODE_IP`, collect read-only
inventory from `nix develop` in `infra/`:

```sh
for resource in processors.hardware.talos.dev memorymodules disks links pcidevices; do
  talosctl get "$resource" --insecure -n "$NODE_IP" -o yaml
done
```

Choose the install disk and any data disk from this inventory by serial, never
by NVMe numbering, and note the connected NIC's MAC.

| Disk | Role |
| --- | --- |
| Smaller NVMe | System disk: Talos and its ephemeral volume (`install_disk_serial`) |
| Larger NVMe | `orb-storage` user volume for orb thread disks, with XFS project quotas |

## Commission with Terraform

Report each step's output to the requesting thread, and stop on anything the
step doesn't expect.

1. **MAC address.** A maintainer adds the connected NIC's MAC under `macs` in
   the `local-networking` Secret Manager secret with `just edit`.
2. **Lease and DNS.** Add the node to `k8s_worker_nodes` in `local-networking`;
   after merge, a maintainer plans and applies that layer. The plan adds only
   the node's DHCP lease and DNS records.
3. **Address.** The node keeps its dynamic address until its lease renews;
   wait for that, or boot the ISO again. Then confirm with maintenance-mode
   reads (`talosctl get links` and `get disks --insecure`) that it answers at
   its static address and lists the expected disk serials.
4. **Node entry.** A maintainer adds the node's disk serials under
   `disk_serials` in the `local-talos` secret with `just edit`. Add the node to
   `workers` in `local-talos/main.tf`, with its disks by serial:
   `install_disk_serial` and the storage selectors.
5. **Disk preparation.** Skip cleanup if the selected disks are ready for
   installation and provisioning. Otherwise, with approval for each disk,
   use `talosctl get disks` and `talosctl get discoveredvolumes` with
   `--insecure -n NODE_IP` from the ISO maintenance boot. Resolve each approved
   serial to exactly one disk and check which partitions belong to it. Leave
   unselected disks, including former local-storage disks, alone. Run
   `talosctl wipe disk DEVICE --insecure -n NODE_IP` on each partition of an
   approved disk before running the same command on its parent disk to clear
   the partition table.
   Stop on errors, including if Talos reports an in-use volume. After clearing
   an old Talos install, reboot into the ISO and verify fresh maintenance mode
   before applying its configuration.
6. **Plan and apply.** After merge, a maintainer runs a targeted plan of the
   node's `talos_machine.worker` from merged `main`. Review that only the
   intended worker and its expected dependencies change. A separate full plan
   may show removal of legacy wipe state entries (`terraform_data` records,
   not disks). Unmount the ISO after verifying disk boot.
7. **Checks.** `talosctl get systemdisk` shows the chosen disk, each user
   volume is ready, `talosctl health` passes, and the node is Ready with its
   labels and taints.
8. **Power.** On the running node, check that the CPU reaches its deepest
   package C-state and that idle wall power matches it.

A taint is registered when the node first joins; changing it later takes
`kubectl taint` as well as the patch.
