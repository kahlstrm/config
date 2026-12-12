{ pkgs, inputs }:
let
  host = inputs.self.nixosConfigurations.pannu.config;
  vmService = host.systemd.services."microvm@agents";
  # Every VM's disk images on pannu, so a new VM is covered too.
  images = pkgs.lib.concatMap (
    name: map (volume: volume.image) host.microvm.vms.${name}.evaluatedConfig.config.microvm.volumes
  ) (builtins.attrNames host.microvm.vms);
in
assert builtins.all
  (name: !(inputs.self.nixosConfigurations.${name}.config.systemd.services ? amp-runner))
  [
    "pannu"
    "zima"
  ];
assert !(host.systemd.services ? amp-runner-storage);
assert !(host.microvm.vms.agents.evaluatedConfig.config.systemd.services ? amp-runner);
pkgs.testers.runNixOSTest {
  name = "agent-storage";
  nodes.host = {
    imports = [
      {
        systemd.services = pkgs.lib.optionalAttrs (host.systemd.services ? agent-storage) {
          agent-storage = {
            inherit (host.systemd.services.agent-storage)
              requires
              after
              before
              script
              ;
            preStart = ''
              mkdir -m 0700 /mnt/agents/amp
              echo preserved > /mnt/agents/amp/state
            '';
            serviceConfig.Type = host.systemd.services.agent-storage.serviceConfig.Type;
          };
        };
      }
    ];
    users.groups.kvm = { };
    users.users.microvm = {
      isSystemUser = true;
      group = "kvm";
    };
    users.groups.amp = { };
    # Simulate the former runner user to check disk isolation.
    users.users.amp = {
      isSystemUser = true;
      group = "amp";
    };
    # The runner's state on the root disk from before the move.
    systemd.tmpfiles.rules =
      builtins.filter (rule: pkgs.lib.hasInfix "/mnt/agents" rule) host.systemd.tmpfiles.rules
      ++ [
        "d /var/lib/amp-runner 0700 amp amp -"
        "f /var/lib/amp-runner/old-state 0600 amp amp - state"
      ];
    virtualisation.fileSystems."/mnt/agents" = {
      device = "tmpfs";
      fsType = "tmpfs";
      options = [
        "nofail"
        "mode=0755"
        "uid=0"
        "gid=0"
        "x-systemd.requires=agent-storage-delay.service"
      ];
    };
    systemd.services.agent-storage-delay = {
      serviceConfig.Type = "oneshot";
      script = ''
        touch /run/agent-storage-waiting
        until test -e /run/release-agent-storage; do sleep 0.1; done
      '';
    };
    systemd.services.agent-network = {
      serviceConfig.Type = "oneshot";
      script = "true";
    };
    systemd.services."microvm@agents" = {
      inherit (vmService) requires after;
      unitConfig.RequiresMountsFor = vmService.unitConfig.RequiresMountsFor;
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        User = "microvm";
      };
      # Every VM's images, as the VMs' own user creates them.
      script = ''
        touch ${pkgs.lib.escapeShellArgs images}
      '';
    };
  };
  testScript = ''
    images = ${builtins.toJSON images}

    host.start()
    host.wait_for_unit("systemd-tmpfiles-setup.service")
    host.wait_until_succeeds("test -e /run/agent-storage-waiting")
    host.fail("mountpoint -q /mnt/agents")
    host.fail("test -e /mnt/agents/home.img")
    host.fail("systemctl is-active amp-runner.service")
    host.succeed("touch /run/release-agent-storage")
    host.wait_until_succeeds("mountpoint -q /mnt/agents")
    host.wait_until_succeeds("test -e ${builtins.head images}", timeout=15)
    assert host.succeed("stat -c '%U:%G' /mnt/agents").strip() == "microvm:kvm"
    host.succeed("su -s /bin/sh microvm -c 'touch /mnt/agents/another-disk.img'")

    host.fail("mountpoint -q /var/lib/amp-runner")
    assert host.succeed("cat /var/lib/amp-runner/old-state").strip() == "state"
    assert host.succeed("cat /mnt/agents/amp/state").strip() == "preserved"
    # amp cannot list the partition or open any VM's disks.
    host.fail("su -s /bin/sh amp -c 'ls /mnt/agents'")
    host.fail("su -s /bin/sh amp -c 'touch /mnt/agents/amp-file'")
    for path in images:
        host.succeed(f"test -e {path}")
        host.fail(f"su -s /bin/sh amp -c 'test -r {path}'")
        host.fail(f"su -s /bin/sh amp -c 'test -w {path}'")
  '';
}
