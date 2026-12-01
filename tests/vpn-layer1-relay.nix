{ pkgs }:
let
  # Throwaway WireGuard test keypairs (never used outside this offline NixOS VM test).
  keys = {
    poenttoeOuter = {
      priv = "${pkgs.writeText "poenttoe-outer.key" "sOARagqS1negKIc10T7bD5AM5WPqBMv7B7n3Y5oOr3A="}";
      pub = "GQ2N9MolSGM6XSMYaFuWaBJDVzSsLwfqRsJoHACWR18=";
    };
    stationaryOuter = {
      priv = "${pkgs.writeText "stationary-outer.key" "iOxZBeDbD3CsAsNcr2Fjzqmai0ePXwPYNDhFN0Tzz2g="}";
      pub = "KqsURy4vsqXjrWdaYZIT1UTiumTYRYs5Qm3sjnyFsQs=";
    };
    stationaryDirect = {
      priv = "${pkgs.writeText "stationary-direct.key" "MDkEXcmyvbcziuPycTGm4oKw71guxyyN4Rvj5dBBoWg="}";
      pub = "qL3/P9dyq93zU4sG3R+Z0QSdwksS67slKqRiWVTddwI=";
    };
    kuberackDirect = {
      priv = "${pkgs.writeText "kuberack-direct.key" "UIyfENiAfQrPog+sh0gW2yUHHzT+EkC8/YM2QbUF7nE="}";
      pub = "MHkI2qhA6I7ZRg4rLBOjJBrthYpwFVM4/lF8Da3WkFg=";
    };
    stationaryRelay = {
      priv = "${pkgs.writeText "stationary-relay.key" "yEwV2/f57cxBbcv0eXwgARD/vIdAft1XN6U2Kc/Wl3g="}";
      pub = "QVIm2+yLXB5ZypEbZukwqM34dgu1r0Wak+/KpxbwJ34=";
    };
    kuberackRelay = {
      priv = "${pkgs.writeText "kuberack-relay.key" "KO8UKn9z9Jlki7q02YXlfDlaw6pKcuLKFrKVWNTw50E="}";
      pub = "IhNpcGVhWQmgw2SwksS2gGhN1nqGp44MHDgaegpVf3U=";
    };
    clientBg = {
      priv = "${pkgs.writeText "client-bg.key" "kGVswQks+pK4afqSCoG8qXexAzDXlj+6374FHJHPNXU="}";
      pub = "PrPU7bIPjBd4KPT7UDjftwUYxBuvoHxawVPIOmL2vjA=";
    };
  };

  # Serves a 32 KiB payload so tests exercise fragmentation / inner WireGuard MTU.
  lanHttpServer = pkgs.writeShellScript "lan-http-server" ''
    exec ${pkgs.python3}/bin/python3 -c '
    from http.server import HTTPServer, BaseHTTPRequestHandler
    import sys
    body = (sys.argv[2] + "\n").encode() + b"x" * 32768
    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def log_message(self, *args): pass
    HTTPServer((sys.argv[1], 8080), H).serve_forever()
    ' "$@"
  '';

  netbirdStubBackend = pkgs.writeShellScript "netbird-stub-backend" ''
    exec ${pkgs.python3}/bin/python3 -c '
    from http.server import HTTPServer, BaseHTTPRequestHandler
    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            body = ("ok:" + self.path).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        def log_message(self, *args): pass
    HTTPServer(("127.0.0.1", 9000), H).serve_forever()
    '
  '';

  commonBase = {
    networking.useDHCP = false;
    virtualisation.vlans = [ 1 ];
    environment.systemPackages = [
      pkgs.curl
      pkgs.iproute2
      pkgs.wireguard-tools
      pkgs.netcat-openbsd
      pkgs.openssh
    ];
  };
in
pkgs.testers.runNixOSTest {
  name = "vpn-layer1-relay";

  nodes = {
    poenttoe = {
      imports = [ commonBase ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "198.51.100.10";
          prefixLength = 24;
        }
      ];
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      networking.firewall = {
        enable = true;
        checkReversePath = "loose";
        # Only outer WG, zero-trust UDP relay, and Caddy HTTP are exposed on WAN.
        allowedUDPPorts = [
          51820
          51822
        ];
        allowedTCPPorts = [ 8080 ];
        # SSH is closed on WAN and reachable only over wg-outer.
        interfaces.wg-outer.allowedTCPPorts = [ 22 ];
        extraCommands = ''
          iptables -P FORWARD DROP
          iptables -t nat -A PREROUTING -i eth1 -p udp --dport 51822 -j DNAT --to-destination 10.255.255.1:51822
          iptables -t nat -A POSTROUTING -o wg-outer -p udp -d 10.255.255.1 --dport 51822 -j MASQUERADE
          iptables -A FORWARD -i eth1 -o wg-outer -p udp -d 10.255.255.1 --dport 51822 -j ACCEPT
          iptables -A FORWARD -i wg-outer -o eth1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        '';
      };

      networking.wireguard.interfaces.wg-outer = {
        ips = [ "10.255.255.2/30" ];
        listenPort = 51820;
        privateKeyFile = keys.poenttoeOuter.priv;
        peers = [
          {
            publicKey = keys.stationaryOuter.pub;
            allowedIPs = [ "10.255.255.1/32" ];
          }
        ];
      };

      services.openssh = {
        enable = true;
        openFirewall = false;
        settings = {
          PermitRootLogin = "no";
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
        };
      };

      systemd.services.netbird-stub = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${netbirdStubBackend}";
      };

      services.caddy = {
        enable = true;
        globalConfig = "auto_https off";
        virtualHosts.":8080".extraConfig = ''
          handle /oauth2/* {
            reverse_proxy 127.0.0.1:9000
          }
          handle /relay* {
            reverse_proxy 127.0.0.1:9000
          }
          handle /management.ManagementService/* {
            reverse_proxy 127.0.0.1:9000
          }
          handle /signalexchange.SignalExchange/* {
            reverse_proxy 127.0.0.1:9000
          }
          handle {
            @private remote_ip 10.255.255.0/30 127.0.0.1
            handle @private {
              reverse_proxy 127.0.0.1:9000
            }
            respond "forbidden" 403
          }
        '';
      };
    };

    stationary = {
      imports = [ commonBase ];
      virtualisation.vlans = pkgs.lib.mkForce [
        1
        2
      ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "198.51.100.20";
          prefixLength = 24;
        }
      ];
      # Real LAN interface (VLAN 2) with downstream host jetkvm (10.1.1.11).
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = "10.1.1.1";
          prefixLength = 24;
        }
      ];
      systemd.network.enable = false;
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      networking.firewall = {
        enable = true;
        checkReversePath = "loose";
        # WAN exposes only the direct inner WG port.
        allowedUDPPorts = [ 51821 ];
        # wg-outer accepts ONLY UDP to the inner relay WG port; poenttoe cannot touch LAN or mgmt.
        interfaces.wg-outer.allowedUDPPorts = [ 51822 ];
        interfaces.wg-direct.allowedTCPPorts = [ 8080 ];
        interfaces.wg-relay.allowedTCPPorts = [ 8080 ];
        extraCommands = ''
          iptables -P FORWARD DROP
          iptables -A FORWARD -i wg-direct -o wg-direct -j ACCEPT
          iptables -A FORWARD -i wg-relay -o wg-relay -j ACCEPT
          iptables -A FORWARD -i wg-direct -o eth2 -j ACCEPT
          iptables -A FORWARD -i eth2 -o wg-direct -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
          iptables -A FORWARD -i wg-relay -o eth2 -j ACCEPT
          iptables -A FORWARD -i eth2 -o wg-relay -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        '';
      };

      systemd.services.router-http = {
        wantedBy = [ "multi-user.target" ];
        after = [ "network-addresses-eth2.service" ];
        requires = [ "network-addresses-eth2.service" ];
        # Bind 0.0.0.0 so 10.255.255.1:8080 would answer if stationary's wg-outer firewall failed open.
        serviceConfig.ExecStart = "${lanHttpServer} 0.0.0.0 stationary-router";
      };

      # Outbound outer tunnel to poenttoe (CGNAT-proof anchor).
      networking.wireguard.interfaces.wg-outer = {
        ips = [ "10.255.255.1/30" ];
        privateKeyFile = keys.stationaryOuter.priv;
        peers = [
          {
            publicKey = keys.poenttoeOuter.pub;
            allowedIPs = [ "10.255.255.2/32" ];
            endpoint = "198.51.100.10:51820";
            persistentKeepalive = 5;
          }
        ];
      };

      # Direct inner WG (metric 150) for kuberack + break-glass admin peer.
      networking.wireguard.interfaces.wg-direct = {
        ips = [ "10.253.1.1/24" ];
        listenPort = 51821;
        privateKeyFile = keys.stationaryDirect.priv;
        allowedIPsAsRoutes = false;
        postSetup = ''
          ${pkgs.iproute2}/bin/ip route replace 10.10.10.0/24 dev wg-direct metric 150
        '';
        peers = [
          {
            publicKey = keys.kuberackDirect.pub;
            allowedIPs = [
              "10.253.1.2/32"
              "10.10.10.0/24"
            ];
          }
          {
            publicKey = keys.clientBg.pub;
            allowedIPs = [ "10.253.1.10/32" ];
          }
        ];
      };

      # Relay inner WG (metric 200, MTU 1340) reachable via poenttoe's zero-trust UDP DNAT.
      networking.wireguard.interfaces.wg-relay = {
        ips = [ "10.253.2.1/30" ];
        listenPort = 51822;
        mtu = 1340;
        privateKeyFile = keys.stationaryRelay.priv;
        allowedIPsAsRoutes = false;
        postSetup = ''
          ${pkgs.iproute2}/bin/ip route replace 10.10.10.0/24 dev wg-relay metric 200
        '';
        peers = [
          {
            publicKey = keys.kuberackRelay.pub;
            allowedIPs = [
              "10.253.2.2/32"
              "10.10.10.0/24"
            ];
          }
        ];
      };
    };

    kuberack = {
      imports = [ commonBase ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "198.51.100.30";
          prefixLength = 24;
        }
      ];
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      networking.firewall = {
        enable = true;
        checkReversePath = "loose";
        interfaces.wg-direct.allowedTCPPorts = [ 8080 ];
        interfaces.wg-relay.allowedTCPPorts = [ 8080 ];
      };

      systemd.services.lan-dummy = {
        wantedBy = [ "multi-user.target" ];
        before = [ "kuberack-http.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "setup-kuberack-lan" ''
            ${pkgs.iproute2}/bin/ip link add lan0 type dummy
            ${pkgs.iproute2}/bin/ip addr add 10.10.10.1/24 dev lan0
            ${pkgs.iproute2}/bin/ip link set lan0 up
          '';
        };
      };

      systemd.services.kuberack-http = {
        wantedBy = [ "multi-user.target" ];
        after = [ "lan-dummy.service" ];
        requires = [ "lan-dummy.service" ];
        serviceConfig.ExecStart = "${lanHttpServer} 10.10.10.1 kuberack-router";
      };

      networking.wireguard.interfaces.wg-direct = {
        ips = [ "10.253.1.2/24" ];
        privateKeyFile = keys.kuberackDirect.priv;
        allowedIPsAsRoutes = false;
        postSetup = ''
          ${pkgs.iproute2}/bin/ip route replace 10.1.1.0/24 dev wg-direct metric 150
        '';
        peers = [
          {
            publicKey = keys.stationaryDirect.pub;
            allowedIPs = [
              "10.253.1.0/24"
              "10.1.1.0/24"
            ];
            endpoint = "198.51.100.20:51821";
            persistentKeepalive = 5;
          }
        ];
      };

      networking.wireguard.interfaces.wg-relay = {
        ips = [ "10.253.2.2/30" ];
        mtu = 1340;
        privateKeyFile = keys.kuberackRelay.priv;
        allowedIPsAsRoutes = false;
        postSetup = ''
          ${pkgs.iproute2}/bin/ip route replace 10.1.1.0/24 dev wg-relay metric 200
        '';
        peers = [
          {
            publicKey = keys.stationaryRelay.pub;
            allowedIPs = [
              "10.253.2.1/32"
              "10.1.1.0/24"
            ];
            # Points at poenttoe's public UDP relay port, but encrypts to stationary's key.
            endpoint = "198.51.100.10:51822";
            persistentKeepalive = 5;
          }
        ];
      };
    };

    # Downstream LAN host behind stationary (VLAN 2) so tests exercise real FORWARD routing.
    jetkvm = {
      networking.useDHCP = false;
      virtualisation.vlans = [ 2 ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "10.1.1.11";
          prefixLength = 24;
        }
      ];
      networking.defaultGateway = "10.1.1.1";
      networking.firewall.allowedTCPPorts = [ 8080 ];
      systemd.services.jetkvm-http = {
        wantedBy = [ "multi-user.target" ];
        after = [ "network-addresses-eth1.service" ];
        requires = [ "network-addresses-eth1.service" ];
        serviceConfig.ExecStart = "${lanHttpServer} 10.1.1.11 jetkvm";
      };
    };

    client = {
      imports = [ commonBase ];
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = "198.51.100.40";
          prefixLength = 24;
        }
      ];
      networking.wireguard.interfaces.wg-bg = {
        ips = [ "10.253.1.10/32" ];
        privateKeyFile = keys.clientBg.priv;
        peers = [
          {
            publicKey = keys.stationaryDirect.pub;
            allowedIPs = [
              "10.253.1.1/32"
              "10.1.1.0/24"
              "10.10.10.0/24"
            ];
            endpoint = "198.51.100.20:51821";
            persistentKeepalive = 5;
          }
        ];
      };
    };
  };

  testScript = ''
    start_all()
    for m in (poenttoe, stationary, jetkvm, kuberack, client):
        m.wait_for_unit("multi-user.target")

    # 1. Wait for outer tunnel (stationary -> poenttoe) and Caddy/SSH readiness.
    stationary.wait_until_succeeds("curl -sf http://10.255.255.2:8080/api/peers | grep -q '^ok:/api/peers$'")
    poenttoe.wait_for_unit("sshd.service")
    jetkvm.wait_for_unit("jetkvm-http.service")

    # 2. Verify Caddy path isolation: public WAN gets /oauth2 & /relay, but 403 on /api & /.
    client.succeed("curl -sf http://198.51.100.10:8080/oauth2/authorize | grep -q '^ok:/oauth2/authorize$'")
    client.succeed("curl -sf http://198.51.100.10:8080/relay | grep -q '^ok:/relay$'")
    client.succeed("test $(curl -s -o /dev/null -w '%{http_code}' http://198.51.100.10:8080/api/peers) = 403")
    client.succeed("test $(curl -s -o /dev/null -w '%{http_code}' http://198.51.100.10:8080/) = 403")
    # Over wg-outer, stationary can reach private /api and / endpoints.
    stationary.succeed("curl -sf http://10.255.255.2:8080/ | grep -q '^ok:/$'")

    # 3. Verify poenttoe SSH is closed on WAN, reachable on wg-outer, and rejects password auth.
    stationary.wait_until_succeeds("ssh-keyscan -T 3 -t ed25519 10.255.255.2 2>/dev/null | grep -q 'ssh-ed25519'")
    client.fail("nc -z -w 2 198.51.100.10 22")
    # Verify only publickey authentication is advertised (no password or keyboard-interactive).
    ssh_out = stationary.succeed(
        "ssh -F /dev/null -o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "
        "-o PubkeyAuthentication=no root@10.255.255.2 true 2>&1 || true"
    )
    assert "Permission denied (publickey)" in ssh_out, f"unexpected ssh output: {ssh_out!r}"

    # 4. Verify Direct WG (metric 150) carries 32 KiB payload to stationary AND forwarded LAN host jetkvm.
    kuberack.wait_until_succeeds(
        "curl -sf --max-time 3 --interface 10.10.10.1 http://10.1.1.1:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^stationary-router$'"
    )
    kuberack.succeed("ip route get 10.1.1.11 | grep -q 'dev wg-direct'")
    kuberack.succeed(
        "curl -sf --max-time 3 --interface 10.10.10.1 http://10.1.1.11:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^jetkvm$'"
    )
    stationary.succeed(
        "curl -sf --max-time 3 --interface 10.1.1.1 http://10.10.10.1:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^kuberack-router$'"
    )

    # 5. Zero-trust negative check: simulate a compromised poenttoe explicitly routing 10.1.1.0/24
    # into wg-outer and verify stationary's INPUT and FORWARD firewall drops every probe.
    poenttoe.succeed(
        "wg set wg-outer peer ${keys.stationaryOuter.pub} allowed-ips 10.255.255.1/32,10.1.1.0/24"
    )
    poenttoe.succeed("ip route replace 10.1.1.0/24 dev wg-outer")
    poenttoe.succeed("ip route get 10.1.1.11 | grep -q 'dev wg-outer'")
    poenttoe.fail("curl -sf --max-time 2 http://10.255.255.1:8080")
    poenttoe.fail("curl -sf --max-time 2 http://10.1.1.1:8080")
    poenttoe.fail("curl -sf --max-time 2 http://10.1.1.11:8080")

    # 6. Simulate CGNAT / direct WG down: failover from metric 150 -> metric 200 zero-trust poenttoe relay.
    kuberack.succeed("ip link set wg-direct down")
    stationary.succeed("ip link set wg-direct down")
    kuberack.wait_until_succeeds(
        "curl -sf --max-time 3 --interface 10.10.10.1 http://10.1.1.11:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^jetkvm$'"
    )
    kuberack.succeed("ip route get 10.1.1.11 | grep -q 'dev wg-relay'")
    # Verify full 32 KiB body survives double-encapsulated MTU (1340) over poenttoe UDP DNAT + stationary FORWARD.
    kuberack.succeed("test $(wc -c < /tmp/r) -gt 32768")
    stationary.succeed(
        "curl -sf --max-time 3 --interface 10.1.1.1 http://10.10.10.1:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^kuberack-router$'"
    )

    # 7. Restore direct WG and verify break-glass admin peer survives poenttoe outage.
    stationary.succeed("ip link set wg-direct up")
    stationary.succeed("ip route replace 10.10.10.0/24 dev wg-direct metric 150")
    kuberack.succeed("ip link set wg-direct up")
    kuberack.succeed("ip route replace 10.1.1.0/24 dev wg-direct metric 150")
    poenttoe.crash()
    client.wait_until_succeeds(
        "curl -sf --max-time 3 http://10.1.1.1:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^stationary-router$'"
    )
    client.succeed(
        "curl -sf --max-time 3 http://10.1.1.11:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^jetkvm$'"
    )
    client.succeed(
        "curl -sf --max-time 3 http://10.10.10.1:8080 -o /tmp/r && head -n1 /tmp/r | grep -q '^kuberack-router$'"
    )
  '';
}
