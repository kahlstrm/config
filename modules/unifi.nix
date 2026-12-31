# Native UniFi Network Application behind nginx TLS.
# Keeps port 8443 closed on the firewall and exposes the UI over HTTPS at `hostName`,
# while opening UniFi's AP inform, STUN, and L2 discovery ports when `openFirewall` is set.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.local.unifi;
in
{
  options.local.unifi = {
    enable = lib.mkEnableOption "UniFi Network Application behind nginx TLS";

    hostName = lib.mkOption {
      type = lib.types.str;
      default = "unifi.kalski.xyz";
      description = "Hostname served by nginx for the UniFi Network Application UI.";
    };

    acmeHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "ha.kalski.xyz";
      description = "security.acme certificate name used by the nginx vhost; null disables useACMEHost.";
    };

    maximumJavaHeapSize = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = 1024;
      description = "Maximum JVM heap size in MiB for the UniFi controller.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open UniFi AP inform/STUN/discovery ports (8080/tcp, 3478/udp, 10001/udp, etc.) without exposing 8443/tcp.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.unifi = {
      enable = true;
      unifiPackage = pkgs.unifi;
      mongodbPackage = pkgs.mongodb-7_0;
      inherit (cfg) openFirewall maximumJavaHeapSize;
    };

    services.nginx = {
      enable = true;
      recommendedGzipSettings = lib.mkDefault true;
      recommendedOptimisation = lib.mkDefault true;
      recommendedProxySettings = lib.mkDefault true;
      recommendedTlsSettings = lib.mkDefault true;

      virtualHosts.${cfg.hostName} = {
        forceSSL = true;
        useACMEHost = lib.mkIf (cfg.acmeHost != null) (lib.mkDefault cfg.acmeHost);
        locations."/" = {
          proxyPass = "https://127.0.0.1:8443";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_ssl_verify off;
            proxy_buffering off;
            proxy_read_timeout 86400s;
          '';
        };
      };
    };

    networking.firewall.allowedTCPPorts = [
      80
      443
    ];
  };
}
