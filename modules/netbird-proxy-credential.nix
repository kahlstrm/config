# Import alongside sops-nix and the proxy service. The secret is a complete
# EnvironmentFile so its contents never pass through Nix evaluation.
{ config, ... }:
{
  sops.secrets.netbird-proxy = {
    format = "binary";
    restartUnits = [ "proxy.service" ];
  };
  systemd.services.proxy.serviceConfig.EnvironmentFile = config.sops.secrets.netbird-proxy.path;
}
