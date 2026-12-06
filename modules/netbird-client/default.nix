# NetBird routing-peer client (side-by-side with Tailscale during Phase 2).
# Reads its per-host setup key from the private secrets input via sops-nix; stays
# disabled until that encrypted file is present.
{
  config,
  lib,
  inputs,
  ...
}:
let
  cfg = config.local.netbirdClient;
  secretPath = "${inputs.secrets}/hosts/${config.networking.hostName}/netbird-setup-key";
  hasSetupKey = builtins.pathExists secretPath;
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
  options.local.netbirdClient = {
    enable = lib.mkEnableOption "NetBird routing peer client enrolled via sops-nix setup key";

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

  config = lib.mkIf (cfg.enable && hasSetupKey) {
    sops.secrets."netbird-setup-key" = {
      sopsFile = secretPath;
      format = "binary";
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
          setupKeyFile = config.sops.secrets."netbird-setup-key".path;
        };
      };
    };
  };
}
