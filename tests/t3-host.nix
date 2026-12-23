# The T3 host keeps its files on its own reserved disk and answers only on allowed networks.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
  host = inputs.self.nixosConfigurations.pannu.config;
  image = "/mnt/shared/.t3-host/disk.img";
  tls = pkgs.runCommand "test-tls" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir $out
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -subj /CN=t3.test -keyout $out/key.pem -out $out/cert.pem
  '';
  dummyServer = pkgs.writeScript "dummy-t3-host" ''
    #!${lib.getExe pkgs.python3Minimal}
    import os
    import socket
    from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

    os.chdir(os.environ["T3_HOST_DIRECTORY"])
    server = ThreadingHTTPServer(("127.0.0.1", int(os.environ["T3_HOST_PORT"])), SimpleHTTPRequestHandler)
    notify = os.environ.get("NOTIFY_SOCKET")
    if notify:
        address = "\0" + notify[1:] if notify.startswith("@") else notify
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
            sock.sendto(b"READY=1", address)
    server.serve_forever()
  '';
in
assert host.local.t3Host.enable;
assert !(lib.elem host.local.t3Host.port host.networking.firewall.allowedTCPPorts);
pkgs.testers.runNixOSTest {
  name = "t3-host";
  node.specialArgs.currentSystemUser = "owner";
  nodes = {
    machine =
      { nodes, ... }:
      {
        imports = [ ../modules/t3-host.nix ];
        virtualisation.emptyDiskImages = [ 1024 ];
        virtualisation.fileSystems = {
          "/mnt/shared" = {
            device = "/dev/vdb";
            fsType = "ext4";
            autoFormat = true;
          };
          # The test VM replaces fileSystems, so pass on pannu's entry.
          "/srv/t3-host" = {
            device = image;
            inherit (host.fileSystems.${host.local.t3Host.mountPoint}) fsType noCheck options;
          };
        };
        local.t3Host = {
          enable = true;
          hostName = "t3.test";
          certificate = "t3.test";
          allowedNetworks = [
            "127.0.0.1"
            nodes.allowed.networking.primaryIPAddress
          ];
          port = 8190;
          inherit image;
          size = "512M";
        };
        # As on pannu, a group may write to the disk that holds the image.
        systemd.services.shared-permissions = {
          requiredBy = [ "t3-host-disk.service" ];
          before = [ "t3-host-disk.service" ];
          unitConfig.RequiresMountsFor = "/mnt/shared";
          serviceConfig.Type = "oneshot";
          script = "chgrp users /mnt/shared; chmod 2775 /mnt/shared";
        };
        users.users.owner.isNormalUser = true;
        services.nginx.enable = true;
        services.nginx.recommendedProxySettings = true;
        services.nginx.virtualHosts."t3.test" = {
          useACMEHost = lib.mkForce null;
          sslCertificate = "${tls}/cert.pem";
          sslCertificateKey = "${tls}/key.pem";
        };
        networking.firewall.allowedTCPPorts = [ 443 ];
      };
    allowed = { };
    other = { };
  };
  testScript =
    { nodes, ... }:
    let
      address = nodes.machine.networking.primaryIPAddress;
    in
    ''
      run = "/home/owner/.local/share/t3-host/run"
      get = "curl -sk --max-time 5 --resolve t3.test:443:${address} -o /dev/null -w '%{http_code}' https://t3.test/"
      ready = get.replace("curl -sk", "curl -skf")

      start_all()
      machine.wait_for_unit("multi-user.target")
      machine.wait_until_succeeds("mountpoint -q /srv/t3-host")

      with subtest("the disk belongs to the owner and its space is reserved"):
          t.assertEqual("owner:700", machine.succeed("stat -c %U:%a /srv/t3-host").strip())
          t.assertEqual("root:700", machine.succeed("stat -c %U:%a /mnt/shared/.t3-host").strip())
          machine.succeed("fstrim --listed-in /etc/fstab --verbose --quiet-unsupported")
          blocks, unit = machine.succeed("stat -c '%b %B' /mnt/shared/.t3-host/disk.img").split()
          t.assertGreaterEqual(int(blocks) * int(unit), 512 * 1024 * 1024)

      with subtest("nothing starts before the program is installed"):
          machine.wait_for_unit("nginx.service")
          machine.wait_for_unit("default.target", "owner")
          machine.fail("systemctl --user --machine=owner@ is-active t3-host.service")
          t.assertEqual("502", allowed.succeed(get))

      with subtest("the service answers on the allowed network only"):
          machine.succeed(
              "su owner -c 'mkdir -p $(dirname " + run + ")'",
              "install -m 755 ${dummyServer} " + run,
              "systemctl --user --machine=owner@ start t3-host.service",
          )
          t.assertEqual(
              "notify",
              machine.succeed("systemctl --user --machine=owner@ show -p Type --value t3-host.service").strip(),
          )
          t.assertEqual(
              "infinity",
              machine.succeed("systemctl --user --machine=owner@ show -p TimeoutStopUSec --value t3-host.service").strip(),
          )
          # Ready notification is sent only after the socket is bound.
          allowed.succeed(ready)
          t.assertEqual("403", other.succeed(get))
          other.fail("curl -s --max-time 5 http://${address}:8190/")

      with subtest("files and the service come back after a power loss"):
          machine.succeed("su owner -c 'echo kept > /srv/t3-host/marker'", "sync")
          machine.crash()
          machine.start()
          allowed.wait_until_succeeds(ready)
          machine.succeed("grep -x kept /srv/t3-host/marker")

      with subtest("restarts only on unexpected failure, not on clean stop or exit 4"):
          t.assertEqual(
              "on-failure",
              machine.succeed("systemctl --user --machine=owner@ show -p Restart --value t3-host.service").strip(),
          )
          t.assertEqual(
              "4",
              machine.succeed(
                  "systemctl --user --machine=owner@ show -p RestartPreventExitStatus --value t3-host.service"
              ).strip(),
          )
          old_pid = machine.succeed("systemctl --user --machine=owner@ show -p MainPID --value t3-host.service").strip()
          before_restarts = int(
              machine.succeed("systemctl --user --machine=owner@ show -p NRestarts --value t3-host.service").strip()
          )
          machine.succeed(f"kill -9 {old_pid}")
          machine.wait_until_succeeds(
              f"test $(systemctl --user --machine=owner@ show -p NRestarts --value t3-host.service) -gt {before_restarts}"
              " && systemctl --user --machine=owner@ is-active -q t3-host.service"
          )
          t.assertNotEqual(
              old_pid,
              machine.succeed("systemctl --user --machine=owner@ show -p MainPID --value t3-host.service").strip(),
          )
          allowed.succeed(ready)

          machine.succeed(
              "printf '#!%s\\nexit 4\\n' ${pkgs.runtimeShell} > " + run,
              "chmod 755 " + run,
          )
          machine.fail("systemctl --user --machine=owner@ restart t3-host.service")
          t.assertEqual(
              "failed",
              machine.succeed("systemctl --user --machine=owner@ show -p ActiveState --value t3-host.service").strip(),
          )
          t.assertEqual(
              "failed",
              machine.succeed("systemctl --user --machine=owner@ show -p SubState --value t3-host.service").strip(),
          )

          machine.succeed(
              "install -m 755 ${dummyServer} " + run,
              "systemctl --user --machine=owner@ reset-failed t3-host.service",
              "systemctl --user --machine=owner@ start t3-host.service",
          )
          allowed.succeed(ready)
          machine.succeed("systemctl --user --machine=owner@ stop t3-host.service")
          t.assertEqual(
              "inactive",
              machine.succeed("systemctl --user --machine=owner@ show -p ActiveState --value t3-host.service").strip(),
          )
          t.assertEqual(
              "dead",
              machine.succeed("systemctl --user --machine=owner@ show -p SubState --value t3-host.service").strip(),
          )

      with subtest("a directory that root did not make is refused"):
          machine.succeed(
              "systemctl --user --machine=owner@ stop t3-host.service",
              "umount /srv/t3-host",
              "systemctl stop t3-host-disk.service",
              "mv /mnt/shared/.t3-host /mnt/shared/moved",
              "install -d -m 700 -o owner /mnt/shared/.t3-host",
          )
          machine.fail("systemctl start t3-host-disk.service")
          machine.fail("systemctl start srv-t3\\\\x2dhost.mount")
    '';
}
