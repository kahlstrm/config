# NetBird routing-peer client (side-by-side with Tailscale during Phase 2).
# Reads its per-host setup key from the private secrets repository via secrets-sync.
{
  config,
  lib,
  ...
}:
let
  cfg = config.local.netbirdClient;
  parsedUrl = builtins.match "^(https?)://([^/]+)/?$" cfg.managementUrl;
  urlScheme = if parsedUrl != null then builtins.elemAt parsedUrl 0 else "https";
  urlAuthority = if parsedUrl != null then builtins.elemAt parsedUrl 1 else cfg.managementUrl;
  defaultPort = if urlScheme == "http" then "80" else "443";
  urlHost =
    if builtins.match ".*:[0-9]+$" urlAuthority != null then
      urlAuthority
    else
      "${urlAuthority}:${defaultPort}";
in
{
  imports = [ ../secrets-sync ];

  options.local.netbirdClient = {
    enable = lib.mkEnableOption "NetBird routing peer client enrolled via secrets-sync setup key";

    managementUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://netbird.kalski.xyz";
      description = "NetBird control plane management URL.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 51820;
      description = "Local WireGuard UDP port for NetBird P2P connections.";
    };

    routingFeatures = lib.mkOption {
      type = lib.types.enum [
        "none"
        "client"
        "server"
        "both"
      ];
      default = "server";
      description = "NetBird kernel routing/forwarding mode.";
    };
  };

  config = lib.mkIf cfg.enable {
    local.secretsSync.secrets."netbird-setup-key" = {
      source = "hosts/${config.networking.hostName}/netbird-setup-key";
      format = "binary";
      reloadUnits = [ "netbird-kalski.service" ];
    };

    services.netbird = {
      useRoutingFeatures = cfg.routingFeatures;
      clients.kalski = {
        port = cfg.port;
        openFirewall = true;
        openInternalFirewall = true;
        hardened = true;
        config = {
          ManagementURL = {
            Scheme = urlScheme;
            Host = urlHost;
          };
          DisableDNS = true;
        };
        login = {
          enable = true;
          setupKeyFile = lib.mkDefault config.local.secretsSync.secrets."netbird-setup-key".path;
        };
      };
    };

    systemd.services.netbird-kalski = {
      after = [ "secrets-sync.service" ];
      wants = [ "secrets-sync.service" ];
      unitConfig.ConditionPathExists = config.services.netbird.clients.kalski.login.setupKeyFile;
    };
  };
}
