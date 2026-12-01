{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "btrfs-ready-retrigger";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../modules/btrfs-ready-retrigger.nix ];

      virtualisation.emptyDiskImages = [
        256
        256
      ];

      # Match zima: headless boot without dropping into emergency mode.
      systemd.enableEmergencyMode = false;

      environment.systemPackages = [
        pkgs.btrfs-progs
        pkgs.util-linux
      ];

      virtualisation.fileSystems."/mnt/data" = {
        device = "/dev/disk/by-partlabel/tank1";
        fsType = "btrfs";
        options = [
          "subvol=@media"
          "compress=zstd"
          "noatime"
          "x-systemd.device-timeout=10s"
        ];
      };

      # Reproduce the 64-btrfs.rules concurrency race deterministically:
      # delay tank1's worker after 64-btrfs.rules sets ID_BTRFS_READY=0 and before
      # udev flushes /run/udev/data, so tank2's `udevadm trigger -p ID_BTRFS_READY=0`
      # fires while tank1 is not yet visible in the udev DB.
      services.udev.extraRules = ''
        ACTION=="add", SUBSYSTEM=="block", ENV{PARTNAME}=="tank1", ENV{ID_BTRFS_READY}=="0", IMPORT{program}="${pkgs.coreutils}/bin/sleep 2"
      '';
    };

  testScript = ''
    # First boot: create a two-device btrfs array matching zima's tank1/tank2 layout.
    machine.start()
    machine.wait_for_unit("multi-user.target")

    machine.succeed("sfdisk /dev/vdb <<EOF\nlabel: gpt\nname=tank1\nEOF")
    machine.succeed("sfdisk /dev/vdc <<EOF\nlabel: gpt\nname=tank2\nEOF")
    machine.succeed("udevadm settle")
    machine.succeed("mkfs.btrfs -f -L tank -d raid1 -m raid1 /dev/vdb1 /dev/vdc1")
    machine.succeed("mkdir -p /tmp/tank && mount /dev/vdb1 /tmp/tank")
    machine.succeed("btrfs subvolume create /tmp/tank/@media")
    machine.succeed("echo ok > /tmp/tank/@media/marker")
    machine.succeed("umount /tmp/tank && sync")

    # Second boot: trigger the udev race and verify /mnt/data mounts cleanly.
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")

    machine.succeed("findmnt /mnt/data")
    assert machine.succeed("cat /mnt/data/marker").strip() == "ok"
    assert machine.succeed("udevadm info -q property --property=ID_BTRFS_READY --value /dev/vdb1").strip() == "1"
    assert machine.succeed("udevadm info -q property --property=ID_BTRFS_READY --value /dev/vdc1").strip() == "1"
  '';
}
