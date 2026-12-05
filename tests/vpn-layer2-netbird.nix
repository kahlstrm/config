# Layer 2 NetBird end-to-end VM lab:
# - Native NixOS netbird-combined (Management, Signal, Relay, STUN, SQLite) + static netbird-dashboard
# - Caddy public :443 listener allows /oauth2/*, gRPC (h2c), /relay* and returns 403 on /api/*, /ws-proxy/*, /
# - Caddy private wg-outer :8080 listener serves Dashboard and /api/* over WireGuard only (unreachable on WAN)
# - Real `terraform apply` of infra/netbird/{main,admin,media,outputs}.tf against the live poenttoe VM
# - Real NetBird peer enrollment (zima router, admin, media) + kernel WireGuard/ACL packet verification
{ pkgs }:
let
  netbirdProvider = pkgs.fetchzip {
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
      management_url = "http://poenttoe.kalski.xyz:8080"
      token          = var.pat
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

  stubSecrets = pkgs.runCommand "netbird-stub-secrets" { } ''
    mkdir -p "$out/netbird"
    touch "$out/netbird/fake-zima-setup-key"
  '';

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
  name = "vpn-layer2-netbird";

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
          "10.255.254.2" = [ "poenttoe.kalski.xyz" ];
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

    # Simulated home LAN router peer: imports the production modules/netbird-client and
    # enrolls via its systemd login unit (without explicit --management-url).
    fake_zima =
      { pkgs, lib, ... }:
      {
        imports = [
          ../modules/netbird-client
          {
            options.sops.secrets = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options = {
                    sopsFile = lib.mkOption { type = lib.types.path; };
                    format = lib.mkOption { type = lib.types.str; };
                    path = lib.mkOption {
                      type = lib.types.str;
                      default = "/run/netbird-zima-key";
                    };
                  };
                }
              );
              default = { };
            };
          }
        ];

        networking.hostName = "fake-zima";
        _module.args.inputs.secrets = stubSecrets;
        local.netbirdClient.enable = true;

        # Seed Caddy's internal CA and defer service start until Terraform has generated the setup key.
        services.netbird.clients.kalski.environment.SSL_CERT_FILE = "/run/netbird-test-ca.crt";
        systemd.services.netbird-kalski.wantedBy = lib.mkForce [ ];

        virtualisation.vlans = [
          1
          2
        ];
        networking.useDHCP = false;
        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "192.0.2.20";
            prefixLength = 24;
          }
        ];
        networking.interfaces.eth2.ipv4.addresses = [
          {
            address = "10.1.1.2";
            prefixLength = 24;
          }
        ];
        networking.hosts = {
          "192.0.2.2" = [ "netbird.kalski.xyz" ];
        };
        networking.firewall.allowedTCPPorts = [
          443
          8443
        ];

        systemd.services.zima-443 = {
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -c 'import http.server; h=type(\"H\",(http.server.BaseHTTPRequestHandler,),{\"do_GET\":lambda s:(s.send_response(200),s.end_headers(),s.wfile.write(b\"ZIMA_443_OK\"))}); http.server.HTTPServer((\"0.0.0.0\",443),h).serve_forever()'";
        };
        systemd.services.zima-8443 = {
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -c 'import http.server; h=type(\"H\",(http.server.BaseHTTPRequestHandler,),{\"do_GET\":lambda s:(s.send_response(200),s.end_headers(),s.wfile.write(b\"ZIMA_8443_OK\"))}); http.server.HTTPServer((\"0.0.0.0\",8443),h).serve_forever()'";
        };

        environment.systemPackages = [
          pkgs.curl
          pkgs.iproute2
          pkgs.jq
          pkgs.tcpdump
          pkgs.wireguard-tools
        ];
      };

    # Simulated home LAN host behind fake_zima on 10.1.1.50.
    fake_lanhost =
      { pkgs, ... }:
      {
        virtualisation.vlans = [ 2 ];
        networking.useDHCP = false;
        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "10.1.1.50";
            prefixLength = 24;
          }
        ];
        networking.defaultGateway = "10.1.1.2";
        networking.firewall.allowedTCPPorts = [ 80 ];

        systemd.services.lan-http = {
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -c 'import http.server; h=type(\"H\",(http.server.BaseHTTPRequestHandler,),{\"do_GET\":lambda s:(s.send_response(200),s.end_headers(),s.wfile.write(b\"LAN_OK\"))}); http.server.HTTPServer((\"0.0.0.0\",80),h).serve_forever()'";
        };
      };

    # Simulated admin peer (allowed to reach router, LAN routes; DNS management disabled; exit node opt-in).
    fake_admin = mkClientNode {
      ip = "192.0.2.30";
      routingFeatures = "client";
      extraConfig =
        { pkgs, ... }:
        {
          networking.firewall.allowedTCPPorts = [ 9999 ];
          systemd.services.admin-9999 = {
            wantedBy = [ "multi-user.target" ];
            after = [ "network.target" ];
            serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -c 'import http.server; h=type(\"H\",(http.server.BaseHTTPRequestHandler,),{\"do_GET\":lambda s:(s.send_response(200),s.end_headers(),s.wfile.write(b\"ADMIN_9999_OK\"))}); http.server.HTTPServer((\"0.0.0.0\",9999),h).serve_forever()'";
          };
        };
    };

    # Simulated media peer (restricted to router:443 only; blocked from other ports and LAN routes).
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
    fake_lanhost.wait_for_unit("lan-http.service")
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

    # Negative WAN checks: admin API, ws-proxy, and Dashboard must return 403 on public :443.
    for path in ["/api/setup", "/api/peers", "/ws-proxy/test", "/"]:
        code = fake_client.succeed(
            f"curl -sk -o /dev/null -w '%{{http_code}}' https://netbird.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Expected 403 on WAN {path}, got {code}"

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

    # Positive wg-outer checks: Dashboard and /api/peers must reach netbird-server on private listener.
    fake_client.succeed("curl -sf http://poenttoe.kalski.xyz:8080/ | grep -qi 'netbird'")
    fake_client.succeed(
        "curl -sf http://poenttoe.kalski.xyz:8080/OidcTrustedDomains.js | grep -q 'http://localhost:8080'"
    )
    code = fake_client.succeed(
        "curl -s -o /dev/null -w '%{http_code}' http://poenttoe.kalski.xyz:8080/api/peers"
    ).strip()
    assert code == "401", f"Expected 401 from netbird-server on wg-outer /api/peers, got {code}"

    # Headless initial setup over wg-outer: mint owner account + PAT, delete seeded Default policy.
    setup_resp = fake_client.succeed(
        "curl -sf -X POST http://poenttoe.kalski.xyz:8080/api/setup "
        "-H 'Content-Type: application/json' "
        "-d '{\"email\":\"admin@kalski.xyz\",\"name\":\"Admin\",\"password\":\"TestPass123!@#\",\"create_pat\":true,\"pat_expire_in\":30}'"
    )
    pat = json.loads(setup_resp)["personal_access_token"]
    assert pat.startswith("nbp_"), f"Unexpected PAT format from /api/setup: {setup_resp}"

    default_policy_id = fake_client.succeed(
        f"curl -sf -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/policies "
        "| jq -er '.[] | select(.name == \"Default\") | .id'"
    ).strip()
    fake_client.succeed(
        f"curl -sf -X DELETE -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/policies/{default_policy_id}"
    )
    fake_client.succeed(
        f"curl -sf -H 'Authorization: Token {pat}' http://poenttoe.kalski.xyz:8080/api/policies | jq -e 'length == 0'"
    )

    # Public WAN MUST still return 403 even with a valid PAT; /api/setup must refuse retry with 412.
    code = fake_client.succeed(
        f"curl -sk -o /dev/null -w '%{{http_code}}' -H 'Authorization: Token {pat}' https://netbird.kalski.xyz/api/peers"
    ).strip()
    assert code == "403", f"Expected 403 on WAN /api/peers with valid PAT, got {code}"
    code = fake_client.succeed(
        "curl -s -o /dev/null -w '%{http_code}' -X POST http://poenttoe.kalski.xyz:8080/api/setup "
        "-H 'Content-Type: application/json' "
        "-d '{\"email\":\"other@kalski.xyz\",\"name\":\"Other\",\"password\":\"TestPass123!@#\",\"create_pat\":true}'"
    ).strip()
    assert code == "412", f"Expected /api/setup to return 412 after setup, got {code}"

    # --- Apply real infra/netbird/{main,admin,media,outputs}.tf verbatim via OpenTofu ---
    fake_client.succeed("cp -r ${netbirdTfSrc} /tmp/tf && chmod -R u+w /tmp/tf")
    fake_client.succeed(
        f"TF_CLI_CONFIG_FILE=${tfCliConfig} TF_VAR_pat='{pat}' "
        "tofu -chdir=/tmp/tf apply -auto-approve -input=false"
    )
    zima_key = fake_client.succeed(
        "TF_CLI_CONFIG_FILE=${tfCliConfig} tofu -chdir=/tmp/tf output -raw zima_setup_key"
    ).strip()
    assert len(zima_key) > 10, f"Unexpected zima_setup_key: {zima_key!r}"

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

    # Export Caddy's internal CA cert so NetBird clients trust https://netbird.kalski.xyz.
    caddy_ca = fake_poenttoe.succeed("cat /var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt")
    fake_zima.succeed(f"printf '%s' '{zima_key}' > /run/netbird-zima-key && chmod 600 /run/netbird-zima-key")
    for node in [fake_zima, fake_admin, fake_media]:
        node.succeed(f"cat <<'EOF' > /run/netbird-test-ca.crt\n{caddy_ca}\nEOF")
        node.succeed("systemctl start netbird-kalski.service")
        node.wait_for_unit("netbird-kalski.service")

    # fake_zima enrolls automatically via modules/netbird-client's netbird-kalski-login.service
    # (no explicit --management-url flag — exercises config.ManagementURL in 50-nixos.json).
    fake_zima.wait_for_unit("netbird-kalski-login.service")
    zima_nb_ip = fake_zima.wait_until_succeeds(
        "netbird-kalski status --json | jq -er '.netbirdIp | select(length > 0)'"
    ).strip().split("/")[0]

    # Reusing zima's one-off key on another peer must be rejected.
    fake_admin.fail(
        f"netbird-kalski up --setup-key '{zima_key}'"
    )
    fake_admin.succeed(f"netbird-kalski up --setup-key '{admin_key}'")
    fake_media.succeed(f"netbird-kalski up --setup-key '{media_key}'")

    # Wait for fake_admin and fake_media peers to come online and get their NetBird overlay IPs.
    def get_peer_ip(node):
        out = node.wait_until_succeeds(
            "netbird-kalski status --json | jq -er '.netbirdIp | select(length > 0)'"
        ).strip()
        return out.split("/")[0]

    admin_nb_ip = get_peer_ip(fake_admin)
    media_nb_ip = get_peer_ip(fake_media)

    # --- Positive checks: fake_admin reaches fake_zima:443, :8443, and fake_lanhost (10.1.1.50) ---
    fake_admin.wait_until_succeeds(f"curl -sf --max-time 3 http://{zima_nb_ip}:443/ | grep -qx 'ZIMA_443_OK'")
    fake_admin.succeed(f"curl -sf --max-time 3 http://{zima_nb_ip}:8443/ | grep -qx 'ZIMA_8443_OK'")
    fake_admin.wait_until_succeeds("curl -sf --max-time 3 http://10.1.1.50/ | grep -qx 'LAN_OK'")

    # Confirm homelab-exit (0.0.0.0/0) is offered to fake_admin, but NOT installed in ANY IPv4
    # routing table (skip_auto_apply = true).
    assert "homelab-exit" in fake_admin.succeed("netbird-kalski networks list")
    fake_admin.fail("ip -4 route show table all | grep -E '(^| )default ' | grep -q 'nb-kalski'")

    # Positive DNS control on fake_media (NetBird DNS active resolves fake_zima's FQDN via
    # systemd-resolved), then verify DNS is disabled on fake_admin (disabled_management_groups)
    # and on fake_zima (modules/netbird-client config.DisableDNS = true).
    zima_fqdn = fake_zima.succeed("netbird-kalski status --json | jq -er '.fqdn'").strip()
    assert zima_fqdn, "Expected non-empty NetBird FQDN on fake_zima"
    fake_media.wait_until_succeeds(f"getent ahostsv4 '{zima_fqdn}' | grep -q '{zima_nb_ip}'")
    fake_admin.fail(f"getent ahostsv4 '{zima_fqdn}'")
    fake_zima.succeed("jq -e '.DisableDNS == true' /var/lib/netbird-kalski/config.json")
    fake_zima.fail(f"getent ahostsv4 '{zima_fqdn}'")

    # --- Positive & negative checks: fake_media reaches fake_zima:443 ONLY; blocked on :8443 and 10.1.1.50 ---
    fake_media.wait_until_succeeds(f"curl -sf --max-time 3 http://{zima_nb_ip}:443/ | grep -qx 'ZIMA_443_OK'")
    fake_media.fail(f"curl -sf --max-time 2 http://{zima_nb_ip}:8443/")

    # Bypass fake_media's local route + WireGuard AllowedIPs to force packets for 10.1.1.50 onto
    # fake_zima's WireGuard tunnel, and prove the SYN arrives on fake_zima's nb-kalski interface
    # and NEVER leaves fake_zima's LAN eth2 interface (dropped by access_control_groups).
    zima_wg_pub = fake_zima.succeed("wg show nb-kalski public-key").strip()
    media_allowed = fake_media.succeed(
        f"wg show nb-kalski allowed-ips | awk '$1 == \"{zima_wg_pub}\" {{print $2}}'"
    ).strip()
    assert media_allowed, f"Could not find fake_zima peer {zima_wg_pub} in fake_media allowed-ips"
    fake_media.succeed(f"wg set nb-kalski peer '{zima_wg_pub}' allowed-ips '{media_allowed},10.1.1.0/24'")
    fake_media.succeed("ip route replace 10.1.1.0/24 dev nb-kalski")
    fake_zima.succeed(
        "rm -f /tmp/media-in.pcap /tmp/media-lan.pcap && "
        "systemd-run --unit=media-cap-in tcpdump -ni nb-kalski --immediate-mode -c 1 'dst host 10.1.1.50 and tcp dst port 80' -w /tmp/media-in.pcap && "
        "systemd-run --unit=media-cap-lan tcpdump -ni eth2 --immediate-mode -c 1 'dst host 10.1.1.50 and tcp dst port 80' -w /tmp/media-lan.pcap"
    )
    fake_zima.wait_until_succeeds("test -f /tmp/media-in.pcap && test -f /tmp/media-lan.pcap")
    fake_media.fail("curl -sf --max-time 2 http://10.1.1.50/")
    fake_zima.wait_until_succeeds("! systemctl is-active media-cap-in")
    fake_zima.succeed("systemctl stop media-cap-lan")
    fake_zima.succeed("tcpdump -nr /tmp/media-in.pcap | grep -q '10.1.1.50.80'")
    lan_capture = fake_zima.succeed("tcpdump -nr /tmp/media-lan.pcap").strip()
    assert lan_capture == "", f"Expected zero media packets on LAN eth2, got: {lan_capture!r}"

    # --- Unidirectional check: fake_zima cannot initiate connections back to fake_admin (bidirectional = false) ---
    fake_zima.fail(f"curl -sf --max-time 2 http://{admin_nb_ip}:9999/")

    # State & secret hygiene on fake_poenttoe.
    fake_poenttoe.succeed("test -f /var/lib/netbird-server/store.db")
    for secret in ["auth-secret", "store-encryption-key"]:
        mode = fake_poenttoe.succeed(f"stat -c '%a' /var/lib/netbird-server/{secret}").strip()
        assert mode == "600", f"Expected mode 600 on {secret}, got {mode}"
  '';
}
