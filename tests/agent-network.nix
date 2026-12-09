{ pkgs }:
let
  # A VM stand-in bound to its boundary like microvm@<name>, which must survive rule changes.
  # Connects from a fixed source port, reusing it while earlier connections linger in TIME_WAIT.
  connectFrom = pkgs.writeShellScript "connect-from" ''
    exec ${pkgs.python3}/bin/python3 -c '
    import socket, sys
    connection = socket.socket()
    connection.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    connection.settimeout(2)
    connection.bind(("", int(sys.argv[1])))
    connection.connect((sys.argv[2], int(sys.argv[3])))
    ' "$@"
  '';
  standIn = boundary: {
    wantedBy = [ "multi-user.target" ];
    requires = [ "${boundary}.service" ];
    after = [ "${boundary}.service" ];
    partOf = [ "${boundary}.service" ];
    serviceConfig.ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
  };
  mkGuest =
    {
      vlan,
      address,
      gateway,
    }:
    {
      virtualisation.vlans = [ vlan ];
      networking.interfaces.eth1 = {
        ipv4.addresses = [
          {
            inherit address;
            prefixLength = 30;
          }
        ];
        ipv6.addresses = [
          {
            address = "fd00::2";
            prefixLength = 64;
          }
        ];
      };
      networking.defaultGateway = gateway;
      networking.nameservers = [ gateway ];
      # The guest firewall admits both, so only the host decides which one a peer reaches.
      networking.firewall.allowedTCPPorts = [
        3773
        3774
      ];
      systemd.services.browser = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 3773 --bind 0.0.0.0";
      };
      systemd.services.other = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 3774 --bind 0.0.0.0";
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.netcat-openbsd
        pkgs.dig
      ];
    };
in
pkgs.testers.runNixOSTest {
  name = "agent-network";
  nodes = {
    host = {
      imports = [ ../modules/agents/vm/network.nix ];
      local.agentNetworks.agent = {
        vm = "agents";
        interface = "eth1";
        hostAddress = "10.83.0.1";
        guestAddress = "10.83.0.2";
        allowedServices.kubernetes-api = {
          address = "192.168.7.2";
          tcpPorts = [ 6443 ];
        };
        # A service on the host itself, like its binary cache, at the guest's gateway address.
        allowedServices.nix-cache = {
          address = "10.83.0.1";
          tcpPorts = [ 5000 ];
        };
        # Wider than the ops instance admits, so the ops side is what keeps 3774 closed.
        allowedServices.ops-t3 = {
          address = "10.83.0.6";
          tcpPorts = [
            3773
            3774
          ];
        };
      };
      # A second instance on its own tap and /30, without allowed services, that admits the first guest's T3 link.
      local.agentNetworks.agent-ops = {
        vm = "ops";
        interface = "eth3";
        hostAddress = "10.83.0.5";
        guestAddress = "10.83.0.6";
        allowedClients.agent = {
          address = "10.83.0.2";
          tcpPorts = [ 3773 ];
        };
      };
      networking.nameservers = [ "192.168.7.2" ];
      # A DHCP lease on QEMU's user network would add a resolver that cannot answer home.test.
      networking.useDHCP = false;
      networking.defaultGateway = {
        address = "8.8.8.2";
        interface = "eth2";
      };
      virtualisation.vlans = [
        1
        2
        3
      ];
      networking.interfaces.eth1 = {
        ipv4.addresses = [
          {
            address = "10.83.0.1";
            prefixLength = 30;
          }
        ];
        ipv6.addresses = [
          {
            address = "fd00::1";
            prefixLength = 64;
          }
        ];
      };
      networking.interfaces.eth3.ipv4.addresses = [
        {
          address = "10.83.0.5";
          prefixLength = 30;
        }
      ];
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = "8.8.8.1";
          prefixLength = 24;
        }
      ];
      networking.interfaces.eth2.ipv4.routes = [
        {
          address = "192.168.7.0";
          prefixLength = 24;
          via = "8.8.8.2";
        }
        {
          address = "100.64.7.0";
          prefixLength = 24;
          via = "8.8.8.2";
        }
      ];
      services.nginx = {
        enable = true;
        virtualHosts.default.locations."/".proxyPass = "http://10.83.0.2:3773";
      };
      # 5001 is open in the host firewall, so only the boundary keeps guests from it.
      networking.firewall.allowedTCPPorts = [
        80
        5001
      ];
      systemd.services.host-cache = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 5000 --bind 0.0.0.0";
      };
      systemd.services.host-other = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 5001 --bind 0.0.0.0";
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.nftables
      ];
      systemd.services.vm-stand-in = standIn "agent-network";
      systemd.services.ops-stand-in = standIn "agent-ops-network";
      specialisation.moved-api.configuration.local.agentNetworks.agent.allowedServices.kubernetes-api.address =
        pkgs.lib.mkForce "192.168.7.3";
    };
    guest = mkGuest {
      vlan = 1;
      address = "10.83.0.2";
      gateway = "10.83.0.1";
    };
    ops = mkGuest {
      vlan = 3;
      address = "10.83.0.6";
      gateway = "10.83.0.5";
    };
    internet = {
      virtualisation.vlans = [ 2 ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "8.8.8.2";
          prefixLength = 24;
        }
        {
          address = "192.168.7.2";
          prefixLength = 24;
        }
        {
          address = "192.168.7.3";
          prefixLength = 24;
        }
        {
          address = "100.64.7.2";
          prefixLength = 24;
        }
      ];
      networking.defaultGateway = "8.8.8.1";
      services.nginx = {
        enable = true;
        virtualHosts.default.locations."/".return = "200 public-web";
      };
      services.openssh.enable = true;
      services.dnsmasq = {
        enable = true;
        settings = {
          no-resolv = true;
          listen-address = "192.168.7.2";
          bind-interfaces = true;
          host-record = "api.home.test,192.168.7.2";
        };
      };
      systemd.services.alternate-dns = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.dnsmasq}/bin/dnsmasq --keep-in-foreground --conf-file=/dev/null --pid-file= --no-resolv --bind-dynamic --listen-address=192.168.7.3 --host-record=alternate.home.test,192.168.7.3";
      };
      systemd.services.api = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 6443 --bind 0.0.0.0";
      };
      networking.firewall.allowedTCPPorts = [
        80
        6443
        53
      ];
      networking.firewall.allowedUDPPorts = [ 53 ];
    };
  };
  testScript = ''
    import shlex

    def fail_all(machine, commands):
        # Run independent single-shot negative probes concurrently on one VM.
        lines = ["failed=0"]
        for idx, cmd in enumerate(commands):
            lines.append(f"({cmd}) >/dev/null 2>&1 & p{idx}=$!")
        for idx, cmd in enumerate(commands):
            msg = shlex.quote(f"unexpectedly succeeded: {cmd}")
            lines.append(f"if wait $p{idx}; then echo {msg} >&2; failed=1; fi")
        lines.append("exit $failed")
        machine.succeed("\n".join(lines))

    start_all()
    host.wait_for_unit("agent-network.service")
    host.wait_for_unit("agent-ops-network.service")
    for machine in [guest, ops]:
        machine.wait_for_unit("browser.service")
        machine.wait_for_unit("other.service")
    internet.wait_for_unit("nginx.service")
    internet.wait_for_unit("api.service")
    internet.wait_for_unit("dnsmasq.service")
    guest.wait_until_succeeds("dig +short +time=2 +tries=1 @10.83.0.1 api.home.test | grep -x 192.168.7.2")
    guest.succeed("dig +tcp +short +time=2 +tries=1 @10.83.0.1 api.home.test | grep -x 192.168.7.2")
    guest.fail("dig +short +time=1 +tries=1 @192.168.7.2 api.home.test")
    internet.fail("dig +short +time=1 +tries=1 @8.8.8.1 api.home.test")
    guest.succeed("curl --fail --max-time 5 http://api.home.test:6443/")
    fail_all(guest, [
        "curl --max-time 2 http://api.home.test:80/",
        "dig +short +time=1 +tries=1 @192.168.7.3 api.home.test",
        "dig +tcp +short +time=1 +tries=1 @192.168.7.3 api.home.test",
    ])
    guest.succeed("curl --fail --max-time 5 http://8.8.8.2 | grep public-web")
    guest.succeed("curl --fail --max-time 5 http://192.168.7.2:6443/")
    # Response traffic from the guest can reach a host-initiated reverse proxy.
    host.succeed("curl --fail --max-time 5 http://127.0.0.1/")
    # The host service is the one host port the guest reaches besides DNS.
    host.wait_for_unit("host-cache.service")
    host.wait_for_unit("host-other.service")
    guest.succeed("curl --fail --max-time 5 http://10.83.0.1:5000/")
    fail_all(guest, [
        "curl --max-time 2 http://192.168.7.3:6443/",
        "curl --fail --max-time 2 http://10.83.0.1",
        "curl --fail --max-time 2 http://192.168.7.2",
        "curl --fail --max-time 2 http://100.64.7.2",
        "curl --max-time 2 http://10.83.0.1:5001/",
        "nc -z -w 2 8.8.8.2 22",
        "nc -6 -z -w 2 fd00::1 80",
    ])
    # A second instance is confined to its own forwarder and services, and the two cannot reach each other.
    ops.wait_until_succeeds("dig +short +time=2 +tries=1 @10.83.0.5 api.home.test | grep -x 192.168.7.2")
    ops.succeed("curl --fail --max-time 5 http://8.8.8.2 | grep public-web")
    host.succeed("curl --fail --max-time 5 http://10.83.0.6:3773/")
    fail_all(ops, [
        "curl --max-time 2 http://192.168.7.2:6443/",
        *(f"curl --max-time 2 http://{target}" for target in ["10.83.0.1", "10.83.0.1:3773", "10.83.0.2:3773", "10.83.0.2:3774", "10.83.0.1:5000", "10.83.0.5:5000", "10.83.0.5:5001"]),
        "dig +short +time=1 +tries=1 @10.83.0.1 api.home.test",
        "dig +tcp +short +time=1 +tries=1 @10.83.0.1 api.home.test",
    ])
    # The first guest reaches only the port both instances allow on the ops guest.
    guest.succeed("curl --fail --max-time 5 http://10.83.0.6:3773/")
    fail_all(guest, [
        *(f"curl --max-time 2 http://{target}" for target in ["10.83.0.5", "10.83.0.5:3773", "10.83.0.6:3774", "10.83.0.6:80"]),
        "dig +short +time=1 +tries=1 @10.83.0.5 api.home.test",
        "dig +tcp +short +time=1 +tries=1 @10.83.0.5 api.home.test",
    ])
    # Each guest is also refused the other instance's guest address as its source.
    guest.succeed("ip address add 10.83.0.6/32 dev eth1")
    fail_all(guest, [
        "curl --interface 10.83.0.6 --max-time 2 http://8.8.8.2",
        "curl --interface 10.83.0.6 --max-time 2 http://192.168.7.2:6443/",
        "dig -b 10.83.0.6 +time=1 +tries=1 @10.83.0.1 api.home.test",
    ])
    ops.succeed("ip address add 10.83.0.2/32 dev eth1")
    ops.fail("curl --interface 10.83.0.2 --max-time 2 http://8.8.8.2")
    ops.succeed("ip address del 10.83.0.2/32 dev eth1")
    # Replies from the admitted port do not let the ops guest open connections from it;
    # the public connection shows the source port itself is usable.
    ops.succeed("systemctl stop browser")
    ops.succeed("${connectFrom} 3773 8.8.8.2 80")
    ops.fail("${connectFrom} 3773 10.83.0.2 3773")
    for table in ["agent_guard", "agent_ops_guard"]:
        host.succeed(f"nft list chain inet {table} guest_source | grep -E 'ip saddr != .* counter packets [1-9]'")
    internet.fail("curl --max-time 2 http://10.83.0.2:3773")
    host.succeed("systemctl reload agent-network")
    host.succeed("systemctl restart firewall")
    guest.wait_until_succeeds("curl --fail --max-time 5 http://8.8.8.2")
    guest.succeed("curl --fail --max-time 5 http://192.168.7.2:6443/")
    fail_all(guest, [
        "curl --max-time 2 http://192.168.7.3:6443/",
        "curl --max-time 2 http://192.168.7.2:80/",
    ])
    guest.wait_until_succeeds("dig +short +time=2 +tries=1 @10.83.0.1 api.home.test | grep -x 192.168.7.2")
    guest.succeed("dig +tcp +short +time=2 +tries=1 @10.83.0.1 api.home.test | grep -x 192.168.7.2")
    internet.wait_for_unit("alternate-dns.service")
    host.succeed("printf 'nameserver 192.168.7.3\\n' > /etc/resolv.conf")
    guest.wait_until_succeeds("dig +short +time=2 +tries=1 @10.83.0.1 alternate.home.test | grep -x 192.168.7.3")
    guest.succeed("dig +tcp +short +time=2 +tries=1 @10.83.0.1 alternate.home.test | grep -x 192.168.7.3")
    guest.fail("curl --max-time 2 http://10.83.0.1")
    # Changing the allowed services reloads the rules without restarting the VM.
    stand_ins = ["vm-stand-in", "ops-stand-in"]
    for unit in stand_ins:
        host.wait_for_unit(f"{unit}.service")
    invocations = {unit: host.succeed(f"systemctl show -P InvocationID {unit}") for unit in stand_ins}
    host.succeed("/run/current-system/specialisation/moved-api/bin/switch-to-configuration test")
    guest.wait_until_succeeds("curl --fail --max-time 5 http://192.168.7.3:6443/")
    guest.fail("curl --max-time 2 http://192.168.7.2:6443/")
    for unit, invocation in invocations.items():
        assert host.succeed(f"systemctl show -P InvocationID {unit}") == invocation, f"{unit} restarted"
  '';
}
