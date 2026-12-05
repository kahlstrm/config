# Layer 2 NetBird control-plane VM test:
# - Native NixOS netbird-combined (Management, Signal, Relay, STUN, SQLite) + static netbird-dashboard
# - Caddy public :443 listener allows /oauth2/*, gRPC (h2c), /relay* and returns 403 on /api/*, /ws-proxy/*, /
# - Caddy private wg-outer :8080 listener serves Dashboard and /api/* over WireGuard only (unreachable on WAN)
{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "vpn-layer2-netbird";

  nodes = {
    poenttoe =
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

    client =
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
          pkgs.wireguard-tools
        ];
      };
  };

  testScript = ''
    start_all()
    poenttoe.wait_for_unit("netbird-server.service")
    poenttoe.wait_for_unit("caddy.service")
    client.wait_for_unit("wireguard-wg-outer.service")

    # Wire the real derived WG public keys between client and poenttoe.
    poenttoe_pub = poenttoe.succeed("wg show wg-outer public-key").strip()
    client_pub = client.succeed("wg show wg-outer public-key").strip()
    poenttoe.succeed(f"wg set wg-outer peer {client_pub} allowed-ips 10.255.254.1/32")
    client.succeed(
        f"wg set wg-outer peer {poenttoe_pub} endpoint 192.0.2.2:51820 allowed-ips 10.255.254.2/32 persistent-keepalive 5"
    )

    # Readiness: wait once for OIDC on public WAN and ping on wg-outer.
    client.wait_until_succeeds(
        "curl -skf https://netbird.kalski.xyz/oauth2/.well-known/openid-configuration | jq -e '.issuer == \"https://netbird.kalski.xyz/oauth2\"'"
    )
    client.wait_until_succeeds("ping -c1 -W1 10.255.254.2")

    # STUN UDP 3479 must be listening on poenttoe.
    poenttoe.succeed("ss -ulnp | grep -q ':3479 '")

    # Negative WAN checks: admin API, ws-proxy, and Dashboard must return 403 on public :443.
    for path in ["/api/setup", "/api/peers", "/ws-proxy/test", "/"]:
        code = client.succeed(
            f"curl -sk -o /dev/null -w '%{{http_code}}' https://netbird.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Expected 403 on WAN {path}, got {code}"

    # Regression check: duplicate Content-Type headers must not bypass the WAN 403 via @grpc.
    for path in ["/api/peers", "/ws-proxy/test"]:
        code = client.succeed(
            f"curl -sk -o /dev/null -w '%{{http_code}}' "
            f"-H 'Content-Type: application/json' -H 'Content-Type: application/grpc' "
            f"https://netbird.kalski.xyz{path}"
        ).strip()
        assert code == "403", f"Duplicate-header bypass on WAN {path}: got {code}"

    # Negative WAN check: private :8080 must not be reachable on WAN.
    client.fail("curl -sf --max-time 2 http://192.0.2.2:8080/")

    # Positive wg-outer checks: Dashboard and /api/peers must reach netbird-server on private listener
    # (401 from netbird-server auth middleware, not 403 from Caddy WAN block).
    client.succeed(
        "curl -sf http://poenttoe.kalski.xyz:8080/ | grep -qi 'netbird'"
    )
    client.succeed(
        "curl -sf http://poenttoe.kalski.xyz:8080/OidcTrustedDomains.js | grep -q 'http://localhost:8080'"
    )
    code = client.succeed(
        "curl -s -o /dev/null -w '%{http_code}' http://poenttoe.kalski.xyz:8080/api/peers"
    ).strip()
    assert code == "401", f"Expected 401 from netbird-server on wg-outer /api/peers, got {code}"

    # State & secret hygiene on poenttoe.
    poenttoe.succeed("test -f /var/lib/netbird-server/store.db")
    for secret in ["auth-secret", "store-encryption-key"]:
        mode = poenttoe.succeed(f"stat -c '%a' /var/lib/netbird-server/{secret}").strip()
        assert mode == "600", f"Expected mode 600 on {secret}, got {mode}"
  '';
}
