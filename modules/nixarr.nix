{
  acmeHost,
  acmeMail,
  peerPort,
  wgConf,
  mediaDir,
  stateDir,
}:
{
  resolvedModules,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    resolvedModules.nixarr
    (import ./nixarr-sso.nix {
      domain = acmeHost;
      authHost = "sonarr.${acmeHost}";
      # The apps keep enforcing API keys.
      apps = [
        "prowlarr"
        "radarr"
        "sonarr"
      ];
    })
  ];
  # give jellyfin access to GPU/render devices
  users.users.jellyfin.extraGroups = [
    "video"
    "render"
  ];

  nixarr = {
    enable = true;
    inherit mediaDir stateDir;
    vpn = {
      enable = true;
      # install this file
      wgConf = wgConf;
      # for debugging VPN
      # vpnTestService = {
      #   enable = true;
      #   port = vpnPort;
      # };
    };

    transmission = {
      enable = true;
      vpn.enable = true;
      peerPort = peerPort;
      privateTrackers.disableDhtPex = true;
    };

    jellyfin = {
      enable = true;
      # Jellyfin 12 (nixos-26.11) migrates its database one way; run state-snapshot.service
      # on zima before major upgrades (infra/docs/adr/2026-11-09-one-runner-per-managed-thing.md).
      expose.https = {
        enable = true;
        domainName = "jellyfin.${acmeHost}";
        acmeMail = acmeMail;
      };
      openFirewall = false; # rely on nginx only
    };

    seerr = {
      enable = true;
      # Seerr 3.5+ (nixos-26.11) pairs with Jellyfin 12 and has one-way migrations; snapshot
      # alongside jellyfin via state-snapshot.service before major upgrades.
      # Preserve the existing state when migrating from the jellyseerr option namespace.
      stateDir = "${stateDir}/jellyseerr";
      expose.https = {
        enable = true;
        domainName = "jellyseerr.${acmeHost}";
        acmeMail = acmeMail;
      };
      openFirewall = false; # rely on nginx only
    };

    sonarr = {
      enable = true;
      openFirewall = false;
    };
    radarr = {
      enable = true;
      openFirewall = false;
    };
    prowlarr = {
      enable = true;
      openFirewall = false;
    };
  };
  # VPN-Confinement routes IPv6 into our IPv4-only tunnel, so AAAA connects blackhole there.
  systemd.services.wg = {
    # VPN-Confinement does not reliably recreate its namespace during a live switch.
    restartIfChanged = false;
    serviceConfig.ExecStartPost = "-${pkgs.iproute2}/bin/ip -6 -n wg route del default dev wg0";
  };

  # Transmission, Seerr and Prowlarr must not start against an unmounted mediaDir.
  systemd.services.transmission.unitConfig.RequiresMountsFor = [ mediaDir ];
  systemd.services.seerr.unitConfig.RequiresMountsFor = [ mediaDir ];
  systemd.services.prowlarr.unitConfig.RequiresMountsFor = [ mediaDir ];

  # Reuse your existing wildcard cert for zima.kalski.xyz
  services.nginx.virtualHosts."jellyfin.${acmeHost}" = {
    enableACME = lib.mkForce false;
    useACMEHost = acmeHost;
  };
  services.nginx.virtualHosts."jellyseerr.${acmeHost}" = {
    enableACME = lib.mkForce false;
    useACMEHost = acmeHost;
  };
  services.nginx.virtualHosts."prowlarr.${acmeHost}" = {
    forceSSL = true;
    useACMEHost = acmeHost;
    locations."/" = {
      proxyPass = "http://127.0.0.1:9696";
      proxyWebsockets = true;
      recommendedProxySettings = true;
    };
  };

  services.nginx.virtualHosts."radarr.${acmeHost}" = {
    forceSSL = true;
    useACMEHost = acmeHost;
    locations."/" = {
      proxyPass = "http://127.0.0.1:7878";
      proxyWebsockets = true;
      recommendedProxySettings = true;
    };
  };

  services.nginx.virtualHosts."sonarr.${acmeHost}" = {
    forceSSL = true;
    useACMEHost = acmeHost;
    locations."/" = {
      proxyPass = "http://127.0.0.1:8989";
      proxyWebsockets = true;
      recommendedProxySettings = true;
    };
  };
}
