{
  hostname ? null,
  acmeHost,
}:
{ lib, ... }:
{
  services.sunshine = {
    enable = true;
    autoStart = true;
    capSysAdmin = true;
    openFirewall = true;
    settings = {
      origin_web_ui_allowed = "pc";
    }
    // lib.optionalAttrs (hostname != null) {
      csrf_allowed_origins = "https://${hostname}";
    };
  };

  # Sunshine defaults to address_family = "ipv4"; keep Avahi from advertising IPv6
  # addresses (including AAAA records over IPv4 mDNS) that Moonlight would hit and
  # get ConnectionRefusedError on.
  services.avahi.settings = {
    server.use-ipv6 = false;
    publish.publish-aaaa-on-ipv4 = false;
  };

  services.nginx = lib.mkIf (hostname != null) {
    enable = true;
    virtualHosts.${hostname} = {
      locations."/" = {
        proxyPass = "https://127.0.0.1:47990";
        proxyWebsockets = true;
      };
      forceSSL = true;
      useACMEHost = acmeHost;
    };
  };
}
