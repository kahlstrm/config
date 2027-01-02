# Layer 2 NetBird end-to-end VM lab:
# - Native NixOS netbird-combined (Management, Signal, Relay, STUN, SQLite) + static netbird-dashboard
# - Caddy public :443 listener allows /oauth2/*, gRPC (h2c), /relay* and returns 403 on /api/*, /ws-proxy/*, /
# - Caddy private wg-outer :8080 listener serves Dashboard and /api/* over WireGuard only (unreachable on WAN)
# - Real `terraform apply` of infra/netbird/{main,admin,media,oidc,outputs}.tf against the live poenttoe VM
# - Real NetBird peer enrollment (zima + pannu routers, admin, media) + kernel WireGuard/ACL packet verification
# - media split DNS, pannu game ports, homelab-exit opt-in, and zima -> pannu HA failover/failback
#   for both admin LAN routes; media forwarding blocked on both routers
{
  pkgs,
  proxyLab ? false,
  sopsModule ? null,
}:
let
  netbirdProvider =
    if proxyLab then
      "${pkgs.callPackage ./netbird-provider.nix { }}/bin"
    else
      pkgs.fetchzip {
        url = "https://github.com/netbirdio/terraform-provider-netbird/releases/download/v0.0.11/terraform-provider-netbird_0.0.11_linux_amd64.zip";
        hash = "sha256-WXSO1CRgw8un2f1rHjAoNAtvKqJ0tQRZAN3OyTzLfa4=";
        stripRoot = false;
      };

  # Bundle only the NetBird IaC files (excluding GCS backend & GCP Secret Manager) so
  # Terraform applies the real production HCL verbatim against the test poenttoe VM.
  netbirdTfSrc = pkgs.runCommand "netbird-tf-src" { } ''
    mkdir -p "$out"
    cp ${../infra/netbird/main.tf} "$out/main.tf"
    cp ${../infra/netbird/admin.tf} "$out/admin.tf"
    cp ${../infra/netbird/media.tf} "$out/media.tf"
    cp ${../infra/netbird/oidc.tf} "$out/oidc.tf"
    cp ${../infra/netbird/outputs.tf} "$out/outputs.tf"
    cat > "$out/provider.tf" <<'EOF'
    terraform {
      required_providers {
        netbird = {
          source  = "netbirdio/netbird"
          version = ">= 0.0.11"
        }
      }
    }

    variable "pat" {
      type      = string
      sensitive = true
    }

    provider "netbird" {
      management_url = "https://netbird-admin.kalski.xyz"
      token          = var.pat
    }

    locals {
      netbird_oidc = {
        google_oidc_client_id     = "test-client-id.apps.googleusercontent.com"
        google_oidc_client_secret = "test-client-secret"
      }
    }
    EOF
  '';

  tfCliConfig = pkgs.writeText "terraform.tfrc" ''
    provider_installation {
      dev_overrides {
        "registry.opentofu.org/netbirdio/netbird" = "${netbirdProvider}"
        "registry.terraform.io/netbirdio/netbird" = "${netbirdProvider}"
      }
      direct {}
    }
  '';

  # A string into the flake source (toString does not copy to the store), so
  # modules/netbird-client's pathExists check evaluates under read-only `nix flake check
  # --no-build`, without building or copying anything; keys are written at test runtime.
  stubSecrets = toString ./fixtures/netbird-secrets;

  # Tiny HTTP responder: replies BODY, or "BODY <client-ip>" with --echo-client so tests
  # can tell which router forwarded (masqueraded) a request.
  httpServer = pkgs.writeText "http-server.py" ''
    import http.server, sys
    port, body, echo = int(sys.argv[1]), sys.argv[2], "--echo-client" in sys.argv[3:]
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write((body + (" " + self.client_address[0] if echo else "")).encode())
    http.server.HTTPServer(("0.0.0.0", port), H).serve_forever()
  '';

  udpEchoServer = pkgs.writeText "udp-echo.py" ''
    import socket, sys
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("0.0.0.0", int(sys.argv[1])))
    while True:
        _, addr = s.recvfrom(1024)
        s.sendto(sys.argv[2].encode(), addr)
  '';

  mkResponder = script: args: {
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${script} ${args}";
  };
  httpService = port: body: mkResponder httpServer "${toString port} ${body}";

  # Minimal sops-nix option stub so production modules/netbird-client evaluates without sops-nix.
  sopsStub =
    { lib, ... }:
    {
      options.sops.secrets = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              sopsFile = lib.mkOption { type = lib.types.path; };
              format = lib.mkOption { type = lib.types.str; };
              path = lib.mkOption { type = lib.types.str; };
            };
          }
        );
        default = { };
      };
    };

  # Simulated home router peer (zima / pannu): imports the production modules/netbird-client
  # and enrolls via its systemd login unit (without explicit --management-url). eth2 sits on
  # the home LAN (10.1.1.0/24), a stand-in kuberack LAN (10.10.10.0/24, really reached via the
  # transit link), and a stand-in "internet" subnet (198.51.100.0/24) that only
  # routers can reach, used to prove homelab-exit traffic egresses through the router.
  mkRouterNode =
    {
      name,
      wanIp,
      lanIp,
      kuberackIp,
      inetIp,
      tcpPorts,
      udpPorts ? [ ],
      services,
    }:
    { pkgs, lib, ... }:
    {
      imports = [
        ../modules/netbird-client
        sopsStub
      ];

      networking.hostName = "fake-${name}";
      _module.args.inputs.secrets = stubSecrets;
      local.netbirdClient.enable = true;
      sops.secrets."netbird-setup-key".path = "/run/netbird-${name}-key";

      # Seed Caddy's internal CA and defer service start until Terraform has generated the setup key.
      services.netbird.clients.kalski.environment.SSL_CERT_FILE = "/run/netbird-test-ca.crt";
      systemd.services = {
        netbird-kalski.wantedBy = lib.mkForce [ ];
      }
      // services;

      virtualisation.vlans = [
        1
        2
      ];
      networking.useDHCP = false;
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = wanIp;
          prefixLength = 24;
        }
      ];
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = lanIp;
          prefixLength = 24;
        }
        {
          address = kuberackIp;
          prefixLength = 24;
        }
        {
          address = inetIp;
          prefixLength = 24;
        }
      ];
      networking.hosts = {
        "192.0.2.2" = [ "netbird.kalski.xyz" ];
      };
      networking.firewall.allowedTCPPorts = tcpPorts;
      networking.firewall.allowedUDPPorts = udpPorts;

      environment.systemPackages = [
        pkgs.curl
        pkgs.iproute2
        pkgs.jq
        pkgs.tcpdump
        pkgs.wireguard-tools
      ];
    };

  mkClientNode =
    {
      ip,
      vlans ? [ 1 ],
      routingFeatures ? "client",
      disableDns ? false,
      extraConfig ? { },
    }:
    { pkgs, lib, ... }:
    {
      imports = [ extraConfig ];

      virtualisation.vlans = vlans;
      services.resolved.enable = true;
      networking.useDHCP = false;
      networking.interfaces.eth1.ipv4.addresses = [
        {
          address = ip;
          prefixLength = 24;
        }
      ];
      networking.hosts = {
        "192.0.2.2" = [ "netbird.kalski.xyz" ];
      };

      services.netbird = {
        useRoutingFeatures = routingFeatures;
        clients.kalski = {
          port = 51820;
          openFirewall = true;
          openInternalFirewall = true;
          hardened = false;
          config = {
            ManagementURL = {
              Scheme = "https";
              Host = "netbird.kalski.xyz:443";
            };
          }
          // lib.optionalAttrs disableDns {
            DisableDNS = true;
          };
          environment = {
            SSL_CERT_FILE = "/run/netbird-test-ca.crt";
          };
        };
      };

      # Start netbird manually in the test script after seeding Caddy's internal CA cert.
      systemd.services.netbird-kalski.wantedBy = lib.mkForce [ ];

      environment.systemPackages = [
        pkgs.curl
        pkgs.iproute2
        pkgs.jq
        pkgs.python3
        pkgs.wireguard-tools
      ];
    };
in
pkgs.testers.runNixOSTest {
  name = if proxyLab then "vpn-netbird-proxy" else "vpn-layer2-netbird";

  imports = pkgs.lib.optional proxyLab {
    nodes = import ./netbird-proxy-nodes.nix { inherit pkgs httpService sopsModule; };
    testScript = pkgs.lib.mkAfter (builtins.readFile ./netbird-proxy.py);
  };
  nodes = {
    fake_poenttoe =
      { pkgs, lib, ... }:
      {
        imports = [ ../modules/netbird-server ];

        virtualisation.vlans = [ 1 ];
        networking.useDHCP = false;
        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "192.0.2.2";
            prefixLength = 24;
          }
        ];

        networking.firewall.allowedUDPPorts = [ 51820 ];
        networking.wireguard.interfaces.wg-outer = {
          ips = [ "10.255.254.2/30" ];
          listenPort = 51820;
          privateKeyFile = "/etc/wg-poenttoe.key";
          peers = [ ];
        };

        environment.etc."wg-poenttoe.key" = {
          text = "oK+v7cW5v2d6r7y6l9r8t0u1v2w3x4y5z6a7b8c9d0E=\n";
          mode = "0600";
        };

        local.netbirdServer = {
          enable = true;
          acme = false;
          disableGeoliteUpdate = true;
        };

        # Enable one-shot PAT minting on /api/setup only inside the automated VM test.
        systemd.services.netbird-server.serviceConfig.Environment = [ "NB_SETUP_PAT_ENABLED=true" ];

        # Seed minimal offline GeoLite2/geonames stubs so netbird-server does not attempt
        # to download them from pkgs.netbird.io inside the air-gapped NixOS VM test.
        systemd.services.netbird-server.preStart = lib.mkBefore ''
          mkdir -p /var/lib/netbird-server
          if [ ! -f /var/lib/netbird-server/GeoLite2-City_20261013.mmdb ]; then
            cp ${pkgs.dbip-country-lite}/share/dbip/dbip-country-lite.mmdb /var/lib/netbird-server/GeoLite2-City_20261013.mmdb
            chmod 600 /var/lib/netbird-server/GeoLite2-City_20261013.mmdb
          fi
          if [ ! -f /var/lib/netbird-server/geonames_20261013.db ]; then
            ${lib.getExe pkgs.sqlite} /var/lib/netbird-server/geonames_20261013.db \
              'CREATE TABLE geonames (geoname_id INTEGER, country_iso_code TEXT, city_name TEXT);'
          fi
        '';

        environment.systemPackages = [
          pkgs.iproute2
          pkgs.wireguard-tools
        ];
      };

    # Management / Terraform operator node connected to fake_poenttoe over wg-outer.
    fake_client =
      { pkgs, ... }:
      {
        virtualisation.vlans = [ 1 ];
        networking.useDHCP = false;
        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "192.0.2.10";
            prefixLength = 24;
          }
        ];
        networking.hosts = {
          "192.0.2.2" = [ "netbird.kalski.xyz" ];
          "10.255.254.2" = [
            "poenttoe.kalski.xyz"
            "netbird-admin.kalski.xyz"
          ];
        };

        networking.wireguard.interfaces.wg-outer = {
          ips = [ "10.255.254.1/30" ];
          privateKeyFile = "/etc/wg-client.key";
          peers = [ ];
        };

        environment.etc."wg-client.key" = {
          text = "mI+t5aU3t0b4p5w4j7p6r8s9t0u1v2w3x4y5z6a7b8E=\n";
          mode = "0600";
        };

        environment.systemPackages = [
          pkgs.curl
          pkgs.jq
          pkgs.opentofu
          pkgs.wireguard-tools
        ];
      };

    fake_zima = mkRouterNode {
      name = "zima";
      wanIp = "192.0.2.20";
      lanIp = "10.1.1.2";
      kuberackIp = "10.10.10.2";
      inetIp = "198.51.100.2";
      tcpPorts = [
        443
        8443
      ];
      services = {
        zima-443 = httpService 443 "ZIMA_443_OK";
        zima-8443 = httpService 8443 "ZIMA_8443_OK";
      };
    };

    # HA failover router (metric 200) that also hosts the media game ports.
    fake_pannu = mkRouterNode {
      name = "pannu";
      wanIp = "192.0.2.21";
      lanIp = "10.1.1.3";
      kuberackIp = "10.10.10.3";
      inetIp = "198.51.100.3";
      tcpPorts = [
        8443
        27020
      ];
      udpPorts = [ 7777 ];
      services = {
        pannu-8443 = httpService 8443 "PANNU_8443_OK";
        pannu-rcon = httpService 27020 "RCON_OK";
        pannu-ark = mkResponder udpEchoServer "7777 ARK_OK";
      };
    };

    # Simulated home LAN host behind the routers on 10.1.1.50, also standing in for an
    # internet host on 198.51.100.10; replies "LAN_OK <client-ip>".
    fake_lanhost =
      { ... }:
      {
        virtualisation.vlans = [ 2 ];
        networking.useDHCP = false;
        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "10.1.1.1";
            prefixLength = 24;
          }
          {
            address = "10.1.1.50";
            prefixLength = 24;
          }
          {
            address = "10.10.10.1";
            prefixLength = 24;
          }
          {
            address = "10.10.10.50";
            prefixLength = 24;
          }
          {
            address = "198.51.100.10";
            prefixLength = 24;
          }
        ];
        networking.firewall = {
          allowedTCPPorts = [
            53
            80
          ];
          allowedUDPPorts = [ 53 ];
        };

        services.dnsmasq = {
          enable = true;
          settings = {
            listen-address = [
              "10.1.1.1"
              "10.10.10.1"
            ];
            bind-interfaces = true;
            no-resolv = true;
            address = [
              "/p.kalski.xyz/10.1.1.10"
              "/zima.kalski.xyz/10.1.1.2"
            ];
          };
        };

        systemd.services.lan-http = mkResponder httpServer "80 LAN_OK --echo-client";
      };

    # Simulated admin peer (allowed to reach router, LAN routes, kalski.xyz split DNS; exit node opt-in).
    fake_admin = mkClientNode {
      ip = "192.0.2.30";
      routingFeatures = "client";
      extraConfig = {
        networking.firewall.allowedTCPPorts = [ 9999 ];
        systemd.services.admin-9999 = httpService 9999 "ADMIN_9999_OK";
      };
    };

    # Simulated media peer (zima:443 + pannu game ports only; blocked from other ports and LAN routes).
    fake_media = mkClientNode {
      ip = "192.0.2.40";
      routingFeatures = "client";
    };
  };

  testScript = ''
    import json

    start_all()
    fake_poenttoe.wait_for_unit("netbird-server.service")
    fake_poenttoe.wait_for_unit("caddy.service")
    fake_client.wait_for_unit("wireguard-wg-outer.service")
    fake_zima.wait_for_unit("zima-443.service")
    fake_zima.wait_for_unit("zima-8443.service")
    fake_pannu.wait_for_unit("pannu-8443.service")
    fake_pannu.wait_for_unit("pannu-rcon.service")
    fake_pannu.wait_for_unit("pannu-ark.service")
    fake_lanhost.wait_for_unit("lan-http.service")
    fake_lanhost.wait_for_unit("dnsmasq.service")
    fake_admin.wait_for_unit("admin-9999.service")

    # Wire the real derived WG public keys between fake_client and fake_poenttoe.
    poenttoe_pub = fake_poenttoe.succeed("wg show wg-outer public-key").strip()
    client_pub = fake_client.succeed("wg show wg-outer public-key").strip()
    fake_poenttoe.succeed(f"wg set wg-outer peer {client_pub} allowed-ips 10.255.254.1/32")
    fake_client.succeed(
        f"wg set wg-outer peer {poenttoe_pub} endpoint 192.0.2.2:51820 allowed-ips 10.255.254.2/32 persistent-keepalive 5"
    )

    # Readiness: wait once for OIDC on public WAN and ping on wg-outer.
    fake_client.wait_until_succeeds(
        "curl -skf https://netbird.kalski.xyz/oauth2/.well-known/openid-configuration | jq -e '.issuer == \"https://netbird.kalski.xyz/oauth2\"'"
    )
    fake_client.wait_until_succeeds("ping -c1 -W1 10.255.254.2")

    # STUN UDP 3479 must be listening on fake_poenttoe.
    fake_poenttoe.succeed("ss -ulnp | grep -q ':3479 '")

    # Export Caddy's internal CA cert for private HTTPS checks and client enrollment.
    caddy_ca = fake_poenttoe.succeed("cat /var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt")
    fake_client.succeed(f"cat <<'EOF' > /run/netbird-test-ca.crt\n{caddy_ca}\nEOF")

    # Negative WAN checks: admin API, ws-proxy, and Dashboard must return 403 on public :443
    # for both netbird.kalski.xyz and netbird-admin.kalski.xyz.
    for path in ["/api/setup", "/api/peers", "/ws-proxy/test", "/"]:
        code = fake_client.succeed(
            f"curl --cacert /run/netbird-test-ca.crt -s -o /dev/null -w '%{{http_code}}' https://netbird.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Expected 403 on WAN netbird.kalski.xyz{path}, got {code}"
        code = fake_client.succeed(
            f"curl --cacert /run/netbird-test-ca.crt --resolve netbird-admin.kalski.xyz:443:192.0.2.2 "
            f"-s -o /dev/null -w '%{{http_code}}' https://netbird-admin.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Expected 403 on WAN netbird-admin.kalski.xyz{path}, got {code}"

    # Regression check: duplicate Content-Type headers must not bypass the WAN 403 via @grpc.
    for path in ["/api/peers", "/ws-proxy/test"]:
        code = fake_client.succeed(
            f"curl -sk -o /dev/null -w '%{{http_code}}' "
            f"-H 'Content-Type: application/json' -H 'Content-Type: application/grpc' "
            f"https://netbird.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Duplicate-header bypass on WAN {path}: got {code}"

    # Negative WAN check: private :8080 must not be reachable on WAN.
    fake_client.fail("curl -sf --max-time 2 http://192.0.2.2:8080/")

    # Positive wg-outer checks: Dashboard and /api/peers must reach netbird-server over private HTTPS
    # (and the break-glass :8080 listener).
    fake_client.succeed("curl --cacert /run/netbird-test-ca.crt -sf https://netbird-admin.kalski.xyz/ | grep -qi 'netbird'")
    fake_client.succeed(
        "curl --cacert /run/netbird-test-ca.crt -sf https://netbird-admin.kalski.xyz/OidcTrustedDomains.js | grep -q 'https://netbird-admin.kalski.xyz'"
    )
    code = fake_client.succeed(
        "curl --cacert /run/netbird-test-ca.crt -s -o /dev/null -w '%{http_code}' https://netbird-admin.kalski.xyz/api/peers"
    ).strip()
    assert code == "401", f"Expected 401 from netbird-server on wg-outer HTTPS /api/peers, got {code}"
    fake_client.succeed("curl -sf http://poenttoe.kalski.xyz:8080/ | grep -qi 'netbird'")
    fake_client.succeed(
        "curl -sf http://poenttoe.kalski.xyz:8080/OidcTrustedDomains.js | grep -q 'http://localhost:8080'"
    )
    fake_client.fail(
        "curl -sf http://poenttoe.kalski.xyz:8080/OidcTrustedDomains.js | grep -q 'https://netbird-admin.kalski.xyz'"
    )
    code = fake_client.succeed(
        "curl -s -o /dev/null -w '%{http_code}' http://poenttoe.kalski.xyz:8080/api/peers"
    ).strip()
    assert code == "401", f"Expected 401 from netbird-server on wg-outer :8080 /api/peers, got {code}"

    # Headless initial setup over wg-outer: mint owner account + PAT.
    # Leave the seeded Default allow-all policy intact so Terraform proves it imports and disables it.
    setup_resp = fake_client.succeed(
        "curl -sf -X POST http://poenttoe.kalski.xyz:8080/api/setup "
        "-H 'Content-Type: application/json' "
        "-d '{\"email\":\"admin@kalski.xyz\",\"name\":\"Admin\",\"password\":\"TestPass123!@#\",\"create_pat\":true,\"pat_expire_in\":30}'"
    )
    pat = json.loads(setup_resp)["personal_access_token"]
    assert pat.startswith("nbp_"), f"Unexpected PAT format from /api/setup: {setup_resp}"

    default_policy_id = fake_client.succeed(
        f"curl -sf -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/policies "
        "| jq -er '.[] | select(.name == \"Default\" and .enabled == true) | .id'"
    ).strip()

    # Public WAN MUST still return 403 even with a valid PAT; /api/setup must refuse retry with 412.
    code = fake_client.succeed(
        f"curl --cacert /run/netbird-test-ca.crt -s -o /dev/null -w '%{{http_code}}' -H 'Authorization: Token {pat}' https://netbird.kalski.xyz/api/peers"
    ).strip()
    assert code == "403", f"Expected 403 on WAN netbird.kalski.xyz /api/peers with valid PAT, got {code}"
    code = fake_client.succeed(
        f"curl --cacert /run/netbird-test-ca.crt --resolve netbird-admin.kalski.xyz:443:192.0.2.2 "
        f"-s -o /dev/null -w '%{{http_code}}' -H 'Authorization: Token {pat}' https://netbird-admin.kalski.xyz/api/peers"
    ).strip()
    assert code == "403", f"Expected 403 on WAN netbird-admin.kalski.xyz /api/peers with valid PAT, got {code}"
    code = fake_client.succeed(
        "curl -s -o /dev/null -w '%{http_code}' -X POST http://poenttoe.kalski.xyz:8080/api/setup "
        "-H 'Content-Type: application/json' "
        "-d '{\"email\":\"other@kalski.xyz\",\"name\":\"Other\",\"password\":\"TestPass123!@#\",\"create_pat\":true}'"
    ).strip()
    assert code == "412", f"Expected /api/setup to return 412 after setup, got {code}"

    # --- Apply real infra/netbird/{main,admin,media,oidc,outputs}.tf verbatim via OpenTofu ---
    fake_client.succeed("cp -r ${netbirdTfSrc} /tmp/tf && chmod -R u+w /tmp/tf")
    tf_env = f"SSL_CERT_FILE=/run/netbird-test-ca.crt TF_CLI_CONFIG_FILE=${tfCliConfig} TF_VAR_pat='{pat}' TF_VAR_zima_dns_label=fake-zima"
    apply_out = fake_client.succeed(
        f"{tf_env} tofu -chdir=/tmp/tf apply -auto-approve -input=false -no-color 2>&1"
    )
    # Before zima enrolls, the zima peer checks must warn (without failing the apply).
    assert "zima_single_peer" in apply_out and "zima_dns_label" in apply_out, (
        f"Expected zima peer check warnings before enrollment:\n{apply_out}"
    )

    # Confirm Terraform imported and disabled the seeded Default policy in-place.
    fake_client.succeed(
        f"curl -sf -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/policies "
        f"| jq -e '.[] | select(.id == \"{default_policy_id}\" and .name == \"Default\" and .enabled == false and (.rules | all(.enabled == false)))'"
    )

    # Second apply must be a clean no-op (import block is idempotent once in state), and a
    # subsequent plan must have zero managed resource changes or imports. (Scoped data reads
    # inside check blocks make `plan -detailed-exitcode` return 2 even with 0 resource changes.)
    reapply_out = fake_client.succeed(
        f"{tf_env} tofu -chdir=/tmp/tf apply -auto-approve -input=false -no-color 2>&1"
    )
    assert "0 added, 0 changed, 0 destroyed" in reapply_out and "Importing" not in reapply_out, (
        f"Expected idempotent second apply, got:\n{reapply_out}"
    )
    fake_client.succeed(
        f"{tf_env} tofu -chdir=/tmp/tf plan -out=/tmp/replan.tfplan -input=false -no-color >/dev/null && "
        f"{tf_env} tofu -chdir=/tmp/tf show -json /tmp/replan.tfplan "
        "| jq -e '[.resource_changes[]? | select(.mode == \"managed\" and (.change.actions != [\"no-op\"] or .change.importing != null))] | length == 0'"
    )
    zima_key = fake_client.succeed(
        "TF_CLI_CONFIG_FILE=${tfCliConfig} tofu -chdir=/tmp/tf output -raw zima_setup_key"
    ).strip()
    assert len(zima_key) > 10, f"Unexpected zima_setup_key: {zima_key!r}"
    pannu_key = fake_client.succeed(
        "TF_CLI_CONFIG_FILE=${tfCliConfig} tofu -chdir=/tmp/tf output -raw pannu_setup_key"
    ).strip()
    assert len(pannu_key) > 10, f"Unexpected pannu_setup_key: {pannu_key!r}"

    # Mint test-only one-off setup keys for admin and media peers using the Terraform-created groups.
    groups = json.loads(
        fake_client.succeed(f"curl -sf -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/groups")
    )
    group_ids = {g["name"]: g["id"] for g in groups}
    for name in ["admin", "media", "zima", "pannu", "admin-routes"]:
        assert name in group_ids, f"Missing expected Terraform group {name}: {group_ids}"

    def mint_key(name, group_name):
        payload = json.dumps({
            "name": name,
            "type": "one-off",
            "expires_in": 3600,
            "revoked": False,
            "auto_groups": [group_ids[group_name]],
            "usage_limit": 1,
            "ephemeral": False,
        })
        resp = fake_client.succeed(
            f"curl -sf -X POST -H 'Authorization: Token {pat}' -H 'Content-Type: application/json' "
            f"-d '{payload}' http://poenttoe.kalski.xyz:8080/api/setup-keys"
        )
        return json.loads(resp)["key"]

    admin_key = mint_key("test-admin", "admin")
    media_key = mint_key("test-media", "media")

    # Seed Caddy's internal CA cert on NetBird clients so they trust https://netbird.kalski.xyz.
    for node, key in [(fake_zima, zima_key), (fake_pannu, pannu_key)]:
        name = node.name.removeprefix("fake_")
        node.succeed(f"printf '%s' '{key}' > /run/netbird-{name}-key && chmod 600 /run/netbird-{name}-key")
    for node in [fake_zima, fake_pannu, fake_admin, fake_media]:
        node.succeed(f"cat <<'EOF' > /run/netbird-test-ca.crt\n{caddy_ca}\nEOF")
        node.succeed("systemctl start netbird-kalski.service")
        node.wait_for_unit("netbird-kalski.service")

    # Routers enroll automatically via modules/netbird-client's netbird-kalski-login.service
    # (no explicit --management-url flag — exercises config.ManagementURL in 50-nixos.json).
    def get_peer_ip(node):
        out = node.wait_until_succeeds(
            "netbird-kalski status --json | jq -er '.netbirdIp | select(length > 0)'"
        ).strip()
        return out.split("/")[0]

    for node in [fake_zima, fake_pannu]:
        node.wait_for_unit("netbird-kalski-login.service")
    zima_nb_ip = get_peer_ip(fake_zima)
    pannu_nb_ip = get_peer_ip(fake_pannu)

    # Once fake_zima is the sole zima-group peer with the expected label, the checks pass.
    plan_out = fake_client.succeed(f"{tf_env} tofu -chdir=/tmp/tf plan -input=false -no-color 2>&1")
    assert "Check block assertion failed" not in plan_out, f"zima peer checks still warn:\n{plan_out}"

    # Reusing zima's one-off key on another peer must be rejected.
    fake_admin.fail(
        f"netbird-kalski up --setup-key '{zima_key}'"
    )
    fake_admin.succeed(f"netbird-kalski up --setup-key '{admin_key}'")
    fake_media.succeed(f"netbird-kalski up --setup-key '{media_key}'")

    # Wait for fake_admin and fake_media peers to come online and get their NetBird overlay IPs.
    admin_nb_ip = get_peer_ip(fake_admin)
    media_nb_ip = get_peer_ip(fake_media)

    # Connections are lazy (opened on first traffic), start relayed via fake_poenttoe, and upgrade
    # to direct P2P a few seconds later, briefly dropping traffic. After a pair's first successful
    # contact, wait for its direct connection and for `reachable` to get through it: the status turns
    # to P2P before the new WireGuard endpoint carries traffic, which single-shot checks would hit.
    def wait_direct(node, peer_ip, reachable):
        node.wait_until_succeeds(
            "netbird-kalski status --json | jq -e '.peers.details[] | "
            f"select(.netbirdIp | startswith(\"{peer_ip}/\") or . == \"{peer_ip}\") | "
            "select(.status == \"Connected\" and .connectionType == \"P2P\")'"
        )
        node.wait_until_succeeds(reachable)

    # --- Positive checks: fake_admin reaches fake_zima:443, :8443, and fake_lanhost (10.1.1.50) ---
    zima_443 = f"curl -sf --max-time 3 http://{zima_nb_ip}:443/ | grep -qx 'ZIMA_443_OK'"
    fake_admin.wait_until_succeeds(zima_443)
    wait_direct(fake_admin, zima_nb_ip, zima_443)
    fake_admin.succeed(f"curl -sf --max-time 3 http://{zima_nb_ip}:8443/ | grep -qx 'ZIMA_8443_OK'")
    # fake_lanhost echoes the source it saw: 10.1.1.2 means primary fake_zima (metric 100) masqueraded it.
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.1.1.50/ | grep -qx 'LAN_OK 10.1.1.2'")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.10.10.50/ | grep -qx 'LAN_OK 10.10.10.2'")
    # fake_admin's tunnel to fake_pannu comes up independently of fake_zima's; wait for it.
    pannu_admin = f"curl -sf --max-time 3 http://{pannu_nb_ip}:8443/ | grep -qx 'PANNU_8443_OK'"
    fake_admin.wait_until_succeeds(pannu_admin)
    wait_direct(fake_admin, pannu_nb_ip, pannu_admin)

    # Confirm homelab-exit (0.0.0.0/0) is offered to fake_admin, but NOT installed in ANY IPv4
    # routing table (skip_auto_apply = true).
    assert "homelab-exit" in fake_admin.succeed("netbird-kalski networks list")
    exit_route = "ip -4 route show table all | grep -E '(^| )default ' | grep -q 'nb-kalski'"
    fake_admin.fail(exit_route)
    fake_admin.fail("curl -sf --max-time 2 http://198.51.100.10/")

    # Opt in to homelab-exit with -a (append): plain `select` replaces the selection and would drop
    # the LAN routes. The default route appears, "internet" traffic egresses via fake_zima, and
    # the LAN route stays selected.
    fake_admin.succeed("netbird-kalski networks select -a homelab-exit")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://198.51.100.10/ | grep -qx 'LAN_OK 198.51.100.2'")
    fake_admin.succeed(exit_route)
    fake_admin.succeed("ip -4 route show table all | grep -E '^10\\.1\\.1\\.0/24 ' | grep -q 'nb-kalski'")

    # Opt back out: the LAN still answers via fake_zima (readiness; the client may renegotiate
    # the tunnel meanwhile), the default route is withdrawn, and the "internet" host is gone.
    fake_admin.succeed("netbird-kalski networks deselect homelab-exit")
    fake_admin.wait_until_succeeds(
        f"! {exit_route} && curl -sf --max-time 3 http://10.1.1.50/ | grep -qx 'LAN_OK 10.1.1.2'"
    )
    fake_admin.fail(exit_route)
    fake_admin.fail("curl -sf --max-time 2 http://198.51.100.10/")

    # Positive DNS control on fake_media and fake_admin (admin receives kalski.xyz split DNS
    # pointing to 10.1.1.1/10.10.10.1 without a catch-all `~.`, while both routers keep DisableDNS = true).
    zima_fqdn = fake_zima.succeed("netbird-kalski status --json | jq -er '.fqdn'").strip()
    assert zima_fqdn, "Expected non-empty NetBird FQDN on fake_zima"
    fake_media.wait_until_succeeds(f"getent ahostsv4 '{zima_fqdn}' | grep -q '{zima_nb_ip}'")
    fake_admin.wait_until_succeeds("getent ahostsv4 p.kalski.xyz | grep -q '^10\\.1\\.1\\.10 '")
    admin_domains = fake_admin.succeed("resolvectl domain nb-kalski").strip()
    assert "~kalski.xyz" in admin_domains and "~." not in admin_domains.split(), (
        f"Expected split-DNS ~kalski.xyz without catch-all ~. on fake_admin, got: {admin_domains!r}"
    )
    fake_media.fail("getent ahostsv4 p.kalski.xyz")
    for router in [fake_zima, fake_pannu]:
        router.succeed("jq -e '.DisableDNS == true' /var/lib/netbird-kalski/config.json")
        router.fail(f"getent ahostsv4 '{zima_fqdn}'")

    # --- Positive & negative checks: fake_media reaches fake_zima:443 ONLY; blocked on :8443 and 10.1.1.50 ---
    fake_media.wait_until_succeeds(zima_443)
    wait_direct(fake_media, zima_nb_ip, zima_443)
    fake_media.fail(f"curl -sf --max-time 2 http://{zima_nb_ip}:8443/")

    # Split DNS: the media-only zone's wildcard CNAME resolves *.zima.kalski.xyz to fake_zima's
    # NetBird IP and serves zima:443 by name; admin peers get the LAN IP from 10.1.1.1 instead.
    fake_media.wait_until_succeeds(f"getent ahostsv4 jellyfin.zima.kalski.xyz | grep -q '^{zima_nb_ip} '")
    fake_media.succeed(f"getent ahostsv4 seerr.zima.kalski.xyz | grep -q '^{zima_nb_ip} '")
    fake_media.succeed("curl -sf --max-time 3 http://jellyfin.zima.kalski.xyz:443/ | grep -qx 'ZIMA_443_OK'")
    fake_admin.succeed("getent ahostsv4 jellyfin.zima.kalski.xyz | grep -q '^10\\.1\\.1\\.2 '")

    # pannu game ports: ARK 7777/udp and RCON 27020/tcp allowed; other pannu ports blocked.
    ark_probe = (
        "python3 -c \"import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(2); "
        f"s.sendto(b'ping', ('{pannu_nb_ip}', 7777)); print(s.recv(64).decode())\" | grep -qx ARK_OK"
    )
    fake_media.wait_until_succeeds(ark_probe)
    wait_direct(fake_media, pannu_nb_ip, f"curl -sf --max-time 3 http://{pannu_nb_ip}:27020/ | grep -qx 'RCON_OK'")
    fake_media.fail(f"curl -sf --max-time 2 http://{pannu_nb_ip}:8443/")

    # Bypass fake_media's local route + WireGuard AllowedIPs to force packets for 10.1.1.50 onto
    # each router's WireGuard tunnel in turn, and prove the SYN arrives on the router's nb-kalski
    # interface and NEVER leaves its LAN eth2 interface (dropped by access_control_groups).
    def assert_media_forwarding_blocked(router):
        router_wg_pub = router.succeed("wg show nb-kalski public-key").strip()
        media_allowed = fake_media.succeed(
            f"wg show nb-kalski allowed-ips | awk '$1 == \"{router_wg_pub}\" {{print $2}}'"
        ).strip()
        assert media_allowed, f"Could not find {router.name} peer {router_wg_pub} in fake_media allowed-ips"
        fake_media.succeed(f"wg set nb-kalski peer '{router_wg_pub}' allowed-ips '{media_allowed},10.1.1.0/24'")
        fake_media.succeed("ip route replace 10.1.1.0/24 dev nb-kalski")
        router.succeed(
            "rm -f /tmp/media-in.pcap /tmp/media-lan.pcap && "
            "systemd-run --unit=media-cap-in tcpdump -ni nb-kalski --immediate-mode -c 1 'dst host 10.1.1.50 and tcp dst port 80' -w /tmp/media-in.pcap && "
            "systemd-run --unit=media-cap-lan tcpdump -ni eth2 --immediate-mode -c 1 'dst host 10.1.1.50 and tcp dst port 80' -w /tmp/media-lan.pcap"
        )
        router.wait_until_succeeds("test -f /tmp/media-in.pcap && test -f /tmp/media-lan.pcap")
        fake_media.fail("curl -sf --max-time 2 http://10.1.1.50/")
        router.wait_until_succeeds("! systemctl is-active media-cap-in")
        router.succeed("systemctl stop media-cap-lan")
        router.succeed("tcpdump -nr /tmp/media-in.pcap | grep -q '10.1.1.50.80'")
        lan_capture = router.succeed("tcpdump -nr /tmp/media-lan.pcap").strip()
        assert lan_capture == "", f"Expected zero media packets on {router.name} LAN eth2, got: {lan_capture!r}"

    for router in [fake_zima, fake_pannu]:
        assert_media_forwarding_blocked(router)

    # --- Unidirectional check: fake_zima cannot initiate connections back to fake_admin (bidirectional = false) ---
    fake_admin.succeed(f"curl -sf --max-time 3 http://{admin_nb_ip}:9999/ | grep -qx 'ADMIN_9999_OK'")
    fake_zima.fail(f"curl -sf --max-time 2 http://{admin_nb_ip}:9999/")

    # --- HA failover: stop NetBird on fake_zima; admin's LAN route moves to fake_pannu (metric 200) ---
    fake_zima.succeed("systemctl stop netbird-kalski.service")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.1.1.50/ | grep -qx 'LAN_OK 10.1.1.3'")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.10.10.50/ | grep -qx 'LAN_OK 10.10.10.3'")

    # Failback: restart NetBird on fake_zima; the metric-100 route wins again.
    fake_zima.succeed("systemctl start netbird-kalski.service")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.1.1.50/ | grep -qx 'LAN_OK 10.1.1.2'")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.10.10.50/ | grep -qx 'LAN_OK 10.10.10.2'")

    # State & secret hygiene on fake_poenttoe.
    fake_poenttoe.succeed("test -f /var/lib/netbird-server/store.db")
    for secret in ["auth-secret", "store-encryption-key"]:
        mode = fake_poenttoe.succeed(f"stat -c '%a' /var/lib/netbird-server/{secret}").strip()
        assert mode == "600", f"Expected mode 600 on {secret}, got {mode}"
  '';
}
