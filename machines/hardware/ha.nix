# Raspberry Pi 5 with Radxa Penta SATA HAT (JMB585 PCIe-to-SATA bridge) and SATA SSD.
#
# Hybrid boot layout: the Pi 5 SPI EEPROM has no JMB585 AHCI driver, so /boot/firmware and
# /boot live on a small microSD card (untouched during normal runtime, written only on NixOS
# switches) while the entire root filesystem (/, /nix/store, Home Assistant, UniFi, logs)
# runs from the Samsung 860 EVO SATA SSD.
{
  lib,
  ...
}:

{
  boot.initrd.availableKernelModules = [
    "pcie-brcmstb"
    "ahci"
    "libahci"
    "libata"
    "sd_mod"
  ];

  # Populate /boot/firmware (GPU firmware, DTBs, config.txt, U-Boot) on every switch.
  hardware.raspberry-pi.firmware = {
    enable = true;
    uboot.enable = true;
  };

  hardware.raspberry-pi.configtxt.settings = {
    all.dtparam = [ "i2c_arm=on" ];
    pi5.dtparam = [ "pciex1" ];
  };

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
    options = [ "noatime" ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "ext4";
    options = [ "noatime" ];
  };

  fileSystems."/boot/firmware" = {
    device = "/dev/disk/by-label/FIRMWARE";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  swapDevices = [ ];
  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  networking.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
}
