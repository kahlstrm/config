{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    ../../modules/btrfs-ready-retrigger.nix
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
    "sr_mod"
    "sdhci_pci"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/boot";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  # Both members of the two-device `tank` array carry the same label, so by-label/tank is
  # ambiguous and randomly boots into emergency mode on systemd 260 (systemd#41552).
  # tank1 is devid 1; GPT partition names are per-partition, so they stay unambiguous.
  fileSystems."/mnt/data" = {
    device = "/dev/disk/by-partlabel/tank1";
    fsType = "btrfs";
    options = [
      "subvol=@media"
      "compress=zstd"
      "noatime"
    ];
  };
  services.btrfs.autoScrub.enable = true;
  services.btrfs.autoScrub.interval = "monthly";
  services.btrfs.autoScrub.fileSystems = [ "/mnt/data" ];

  swapDevices = [ ];
  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver # VAAPI iHD driver for Broadwell+
      vpl-gpu-rt # oneVPL runtime for QSV (11th gen+)
      intel-compute-runtime # optional, but often useful
      libva-utils # for vainfo
    ];
  };
  # Enables DHCP on each ethernet and wireless interface. In case of scripted networking
  # (the default) this is the recommended approach. When using systemd-networkd it's
  # still possible to use this option, but it's recommended to use it in conjunction
  # with explicit per-interface declarations with `networking.interfaces.<interface>.useDHCP`.
  networking.useDHCP = lib.mkDefault true;
  # networking.interfaces.enp1s0.useDHCP = lib.mkDefault true;
  # networking.interfaces.enp2s0.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
