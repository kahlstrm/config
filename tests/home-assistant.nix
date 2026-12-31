# Exercises modules/home-assistant.nix and modules/unifi.nix behind nginx TLS,
# verifying reverse-proxy access, loopback/firewall isolation of backend ports,
# and UniFi AP inform reachability from a LAN peer.
{ pkgs }:
let
  haHost = "ha.kalski.xyz";
  unifiHost = "unifi.kalski.xyz";
  testCert = "${pkgs.path}/nixos/tests/common/acme/server/acme.test.cert.pem";
  testKey = "${pkgs.path}/nixos/tests/common/acme/server/acme.test.key.pem";
in
pkgs.testers.runNixOSTest {
  name = "home-assistant";

  nodes = {
    ha =
      { lib, ... }:
      {
        imports = [
          ../modules/home-assistant.nix
          ../modules/unifi.nix
        ];

        virtualisation = {
          memorySize = 3072;
          cores = 2;
        };

        local.homeAssistant = {
          enable = true;
          acmeHost = null;
          # Keep the VM test closure light while exercising the real module and HTTP/proxy stack.
          extraComponents = [ "default_config" ];
        };

        local.unifi = {
          enable = true;
          acmeHost = null;
          maximumJavaHeapSize = 512;
        };

        services.nginx.virtualHosts = lib.genAttrs [ haHost unifiHost ] (_: {
          sslCertificate = testCert;
          sslCertificateKey = testKey;
        });
      };

    client =
      { pkgs, ... }:
      {
        environment.systemPackages = [
          pkgs.curl
          pkgs.jq
          pkgs.python3
        ];
      };
  };

  testScript = ''
    start_all()
    ha.wait_for_unit("nginx.service")
    ha.wait_for_unit("home-assistant.service")
    ha.wait_for_unit("unifi.service")
    client.wait_for_unit("multi-user.target")

    ha_ip = ha.succeed("ip -4 -o addr show dev eth1 | awk '{split($4,a,\"/\"); print a[1]}'").strip()
    assert ha_ip, "Expected IPv4 address on ha eth1"

    # Wait for both backends to answer through nginx TLS from the LAN client.
    # Fresh HA redirects / to /onboarding.html, so follow redirects (-L) and verify /api/onboarding.
    client.wait_until_succeeds(
        f"curl -skfL --max-time 5 --resolve ${haHost}:443:{ha_ip} https://${haHost}/ | grep -qi 'Home Assistant'",
        timeout=120,
    )
    client.succeed(
        f"curl -skf --max-time 5 --resolve ${haHost}:443:{ha_ip} https://${haHost}/api/onboarding "
        "| jq -e 'type == \"array\" and length > 0'"
    )
    client.wait_until_succeeds(
        f"curl -skf --max-time 5 --resolve ${unifiHost}:443:{ha_ip} https://${unifiHost}/status "
        "| jq -e '.meta.rc == \"ok\" and .meta.up == true'",
        timeout=120,
    )

    # HTTP redirects to HTTPS on both hostnames.
    for host in ("${haHost}", "${unifiHost}"):
        code, loc = client.succeed(
            f"curl -s -o /dev/null -w '%{{http_code}} %{{redirect_url}}' --resolve {host}:80:{ha_ip} http://{host}/"
        ).split(" ", 1)
        assert code == "301" and loc == f"https://{host}/", f"{host}: got {code} {loc!r}"

    # Home Assistant binds strictly to loopback and is unreachable at the TCP layer on :8123.
    listeners = ha.succeed("ss -ltnH 'sport = :8123' | awk '{print $4}'").split()
    assert listeners == ["127.0.0.1:8123"], f"Expected loopback-only HA listener, got {listeners}"

    def tcp_probe(port):
        return (
            f"python3 -c \"import socket; s = socket.create_connection(('{ha_ip}', {port}), timeout=2); s.close()\""
        )

    client.fail(tcp_probe(8123))

    # UniFi's :8443 UI listener is blocked at the TCP layer by the firewall, while :8080 (AP inform) is open.
    client.fail(tcp_probe(8443))
    client.succeed(tcp_probe(8080))

    # Seeded YAML include files exist with hass ownership.
    for f in ("automations.yaml", "scripts.yaml", "scenes.yaml"):
        owner = ha.succeed(f"stat -c '%U:%G' /var/lib/hass/{f}").strip()
        assert owner == "hass:hass", f"/var/lib/hass/{f}: got owner {owner!r}"
  '';
}
