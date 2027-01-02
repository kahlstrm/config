{
  pkgs,
  httpService,
  sopsModule,
}:
let
  inventory = builtins.fromJSON (builtins.readFile ../inventory/services.json);
  labPython = pkgs.python3.withPackages (ps: [
    ps.aiohttp
    ps.requests
    ps.beautifulsoup4
  ]);
  fixture = "${labPython}/bin/python3 ${./netbird-proxy-fixture.py}";
  video = pkgs.runCommand "lab-video" { } ''
    mkdir "$out"
    ${pkgs.jellyfin-ffmpeg}/bin/ffmpeg -v error -f lavfi -i testsrc2=size=160x90:rate=10 \
      -t 4 -c:v libx264 -movflags +faststart "$out/Example.mp4"
  '';
  player = "${fixture} jellyfin-play \"$@\"";
  acmeFixtures = pkgs.path + "/nixos/tests/common/acme";
  # Use Pebble's isolated TXT record API in place of a public DNS provider.
  dnsHook = pkgs.writeShellScript "lab-dns" ''
    set -eu
    case "$1" in
      present) op=set-txt ;;
      cleanup) op=clear-txt ;;
      *) exit 1 ;;
    esac
    ${pkgs.curl}/bin/curl -fsS --data @- "http://127.0.0.1:8055/$op" <<EOF
    {"host":"$2","value":"''${3:-}"}
    EOF
  '';
  proxy = name: suffix: {
    imports = [
      (acmeFixtures + "/client")
      sopsModule
      ../modules/netbird-proxy-credential.nix
    ];
    # The lab issues its first ciphertext after Management boots.
    sops = {
      useSystemdActivation = true;
      validateSopsFiles = false;
      age.sshKeyFile = "/var/lib/lab-host";
      age.sshKeyPaths = [ ];
      gnupg.sshKeyPaths = [ ];
      secrets.netbird-proxy.sopsFile = "/var/lib/proxy.enc";
    };
    systemd.services.sops-install-secrets.unitConfig.ConditionPathExists = "/var/lib/proxy.enc";
    security.acme.certs."${name}.example.test" = {
      domain = "*.${name}.example.test";
      dnsProvider = "exec";
      dnsResolver = "192.0.2.63:53";
      dnsAuthoritativePropagationCheck = false;
      environmentFile = pkgs.writeText "lab-dns.env" ''
        EXEC_PATH=${dnsHook}
        EXEC_POLLING_INTERVAL=1
        EXEC_SEQUENCE_INTERVAL=1
      '';
      # Ensure the second order exercises renewal immediately.
      extraLegoRenewFlags = [
        "--renew-force"
        "--ari-disable"
      ];
    };
    virtualisation.vlans = [
      1
      2
    ];
    networking.useDHCP = false;
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "192.0.2.${suffix}";
        prefixLength = 24;
      }
    ];
    networking.interfaces.eth2.ipv4.addresses = [
      {
        address = "10.1.1.${suffix}";
        prefixLength = 24;
      }
    ];
    # Alpha resolves management via the home resolver. Beta uses the WAN.
    networking.hosts = pkgs.lib.optionalAttrs (name == "beta") {
      "192.0.2.2" = [ "netbird.kalski.xyz" ];
    };
    networking.interfaces.eth2.ipv4.routes = [
      {
        address = "10.30.0.0";
        prefixLength = 24;
        via = "10.1.1.1";
      }
    ];
    networking.firewall.interfaces.eth2.allowedTCPPorts = [ 443 ];
    # Each guest publishes only its own challenge zone. The update API
    # stays on loopback. The resolver delegates queries by zone below.
    networking.firewall.interfaces.eth1.allowedUDPPorts = [
      51825
      8053
    ];
    networking.firewall.interfaces.eth1.allowedTCPPorts = [ 8053 ];
    systemd.services.pebble-challtestsrv = {
      wantedBy = [ "multi-user.target" ];
      before = [ "acme-order-renew-${name}.example.test.service" ];
      serviceConfig.ExecStart = "${pkgs.pebble}/bin/pebble-challtestsrv -dnsserver :8053 -management 127.0.0.1:8055";
    };
    environment.systemPackages = [ pkgs.openssl ];
    environment.etc."lab-media".text = "0123456789";
    systemd.services.backend = httpService 9099 name;
    systemd.services.lan-backend =
      if name == "alpha" then
        {
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig.ExecStart = "${fixture} serve";
        }
      else
        httpService 9100 "lan-${name}";
    systemd.services.proxy = {
      after = [ "backend.service" ];
      environment = {
        NB_PROXY_MANAGEMENT_ADDRESS = "https://netbird.kalski.xyz:443";
        NB_PROXY_DOMAIN = "${name}.example.test";
        NB_PROXY_PRIVATE = "true";
        NB_PROXY_WG_PORT = "51825";
        NB_PROXY_CERTIFICATE_DIRECTORY = "/var/lib/acme/${name}.example.test";
        NB_PROXY_CERTIFICATE_FILE = "fullchain.pem";
        NB_PROXY_CERTIFICATE_KEY_FILE = "key.pem";
        SSL_CERT_FILE = "/run/management.crt";
      };
      serviceConfig = {
        ExecStart = "${pkgs.netbird-proxy}/bin/netbird-proxy";
        WorkingDirectory = "/run";
      };
    };
  };
in
{
  acme = { lib, ... }: {
    imports = [ (acmeFixtures + "/server") ];
    virtualisation.vlans = [ 1 ];
    networking.useDHCP = false;
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "192.0.2.63";
        prefixLength = 24;
      }
    ];
    networking.nameservers = lib.mkForce [ "127.0.0.1" ];
    networking.firewall.allowedTCPPorts = [
      53
    ];
    networking.firewall.allowedUDPPorts = [ 53 ];
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        no-resolv = true;
        cache-size = 0;
        server = [
          "/_acme-challenge.alpha.example.test/192.0.2.61#8053"
          "/_acme-challenge.beta.example.test/192.0.2.62#8053"
        ];
      };
    };
    environment.systemPackages = [ pkgs.dnsutils ];
  };
  fake_admin.environment.etc."player".text = player;
  fake_tv.environment.etc."player".text = player;
  fake_client.environment.systemPackages = [
    pkgs.age
    pkgs.sops
    pkgs.just
  ];
  fake_client.environment.etc = {
    "tokens/proxy.just".source = ../infra/netbird/proxy.just;
    "tokens/proxy-tokens".source = ../infra/netbird/proxy-tokens;
    "tokens/lab.tf".source = ./netbird-tokens.tf;
    "inventory/services.json".source = ../inventory/services.json;
    "lab-services/private-services".source = ../infra/netbird/private-services;
    "lab-services/lab.tf".source = ./netbird-private.tf;
  };
  fake_admin.environment.systemPackages = [ pkgs.openssl ];
  fake_lanhost.networking.hosts."10.1.1.61" = [ "shared.alpha.example.test" ];
  fake_lanhost.environment.etc."lab-client".text = "${fixture} applications";
  fake_lanhost.environment.systemPackages = [ pkgs.openssl ];
  # A separate routed segment stands in for unmanaged media clients.
  # Only the HTTPS listener on alpha is reachable across this boundary.
  fake_tv = {
    virtualisation.vlans = [ 3 ];
    networking.useDHCP = false;
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "10.30.0.10";
        prefixLength = 24;
      }
    ];
    networking.defaultGateway = "10.30.0.1";
    networking.nameservers = [ "10.30.0.1" ];
  };
  fake_lanhost.virtualisation.vlans = pkgs.lib.mkAfter [ 3 ];
  fake_lanhost.networking.interfaces.eth2.ipv4.addresses = [
    {
      address = "10.30.0.1";
      prefixLength = 24;
    }
  ];
  fake_lanhost.services.dnsmasq.settings = {
    listen-address = [ "10.30.0.1" ];
    address = [
      "/netbird.kalski.xyz/10.1.1.60"
      "/shared.alpha.example.test/10.1.1.61"
      "/jellyfin.alpha.example.test/10.1.1.61"
    ];
  };
  fake_lanhost.boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
  fake_lanhost.networking.nftables = {
    enable = true;
    tables.media = {
      family = "inet";
      content = ''
        chain forward {
          type filter hook forward priority filter; policy drop;
          ct state established,related accept
          iifname "eth2" oifname "eth1" ip saddr 10.30.0.0/24 ip daddr 10.1.1.61 tcp dport 443 accept
          iifname "eth2" ip daddr 10.1.1.62 tcp dport 443 counter drop
        }
      '';
    };
  };
  proxy_a = {
    imports = [ (proxy "alpha" "61") ];
    virtualisation.memorySize = 2048;
    virtualisation.diskSize = 8192;
    # Direct cluster targets reject loopback. Keep the port local with
    # the guest firewall and bind only to this guest's LAN address.
    services.sonarr = pkgs.lib.recursiveUpdate (import ../modules/servarr-external.nix) {
      enable = true;
      openFirewall = false;
      settings.server.bindaddress = "10.1.1.61";
      settings.server.port = inventory.sonarr.port;
    };
    services.jellyfin = {
      enable = true;
      openFirewall = false;
    };
    environment.etc."setup-media".text = "${fixture} jellyfin-setup ${video}";
    networking.nameservers = [ "10.1.1.1" ];
  };
  proxy_b = {
    imports = [ (proxy "beta" "62") ];
    networking.hosts."10.1.1.61" = [ "login.alpha.example.test" ];
    environment.etc."lab-client".text = "${fixture} login";
  };

  # Only the two proxy guests need the control stream. Retain the normal
  # HTTPS virtual host, including its default refusal of other paths.
  fake_poenttoe =
    { config, lib, ... }:
    let
      server = config.local.netbirdServer;
    in
    {
      virtualisation.vlans = lib.mkAfter [ 2 ];
      networking.interfaces.eth2.ipv4.addresses = [
        {
          address = "10.1.1.60";
          prefixLength = 24;
        }
      ];
      networking.hosts."127.0.0.1" = [ server.domain ];
      systemd.services.netbird-server.environment.SSL_CERT_FILE = "/run/lab-issuer.crt";
      services.caddy.virtualHosts."${server.domain}".extraConfig = lib.mkBefore ''
        @labCallback {
          method GET
          remote_ip 192.0.2.62
          path /api/reverse-proxy/callback
        }
        handle @labCallback {
          reverse_proxy 127.0.0.1:${toString server.listenPort}
        }
        @labProxy {
          remote_ip 10.1.1.61 192.0.2.62
          header Content-Type application/grpc*
          path /management.ProxyService/*
        }
        handle @labProxy {
          reverse_proxy h2c://127.0.0.1:${toString server.listenPort}
        }
      '';
    };
}
