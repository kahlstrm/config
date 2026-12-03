{ pkgs, ... }:
{
  # 64-btrfs.rules runs `udevadm trigger -s block -p ID_BTRFS_READY=0` when the
  # last member of a multi-device btrfs array probes, which races with an earlier
  # member's udev worker flushing ID_BTRFS_READY=0 to /run/udev/data/ (systemd#41552).
  # Re-triggering once initial coldplug workers have settled clears the stuck
  # SYSTEMD_READY=0 before local mounts time out.
  systemd.services.btrfs-ready-retrigger = {
    description = "Re-trigger btrfs block devices stuck at ID_BTRFS_READY=0";
    unitConfig.DefaultDependencies = false;
    after = [ "systemd-udev-trigger.service" ];
    before = [
      "local-fs-pre.target"
      "shutdown.target"
    ];
    conflicts = [ "shutdown.target" ];
    wantedBy = [ "local-fs-pre.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = [
        "${pkgs.systemd}/bin/udevadm settle"
        "${pkgs.systemd}/bin/udevadm trigger --settle --action=change --subsystem-match=block --property-match=ID_BTRFS_READY=0"
      ];
    };
  };
}
