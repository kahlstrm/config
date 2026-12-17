{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.local.netbirdServer;
  dataDir = "/var/lib/netbird-server";
  runtimeConfig = "/run/netbird-server/config.yaml";
  dashboardDrv = config.services.netbird.server.dashboard.finalDrv;
  localDashboardDrv = dashboardDrv.overrideAttrs (old: {
    env = (old.env or { }) // {
      NETBIRD_MGMT_API_ENDPOINT = "http://localhost:${toString cfg.privatePort}";
      NETBIRD_MGMT_GRPC_API_ENDPOINT = "http://localhost:${toString cfg.privatePort}";
    };
  });
  useAdminDnsAcme = cfg.acme && cfg.adminAcmeEnvironmentFile != null;
  publicTlsBlock =
    if cfg.acme then
      ''
        tls {
          issuer acme {
            disable_http_challenge
          }
        }
      ''
    else
      "tls internal";
  adminTlsBlock =
    if useAdminDnsAcme then
      "tls /var/lib/acme/${cfg.adminDomain}/fullchain.pem /var/lib/acme/${cfg.adminDomain}/key.pem"
    else
      "tls internal";
  privateHandlers = dashboardRoot: ''
    @grpc {
      header Content-Type application/grpc*
      path /management.ManagementService/* /signalexchange.SignalExchange/*
    }
    handle @grpc {
      reverse_proxy h2c://127.0.0.1:${toString cfg.listenPort}
    }

    @backend path /api/* /oauth2/* /relay* /ws-proxy/*
    handle @backend {
      reverse_proxy 127.0.0.1:${toString cfg.listenPort}
    }

    handle {
      root * ${dashboardRoot}
      try_files {path} {path}.html {path}/ /404.html
      file_server
    }
  '';
in
{
  options.local.netbirdServer = {
    enable = lib.mkEnableOption "self-hosted NetBird combined server behind Caddy";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "netbird.kalski.xyz";
      description = "Public domain for NetBird OIDC, gRPC, and relay traffic.";
    };

    adminDomain = lib.mkOption {
      type = lib.types.str;
      default = "netbird-admin.kalski.xyz";
      description = "Private HTTPS domain for the NetBird Admin API and Dashboard (403 outside privateAllowedCidrs).";
    };

    privateAllowedCidrs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "127.0.0.1/32"
        "10.255.254.0/30"
      ];
      description = "Client CIDRs allowed to reach the private HTTPS admin listener.";
    };

    privateAddress = lib.mkOption {
      type = lib.types.str;
      default = "10.255.254.2";
      description = "Private WireGuard address for the admin API and Dashboard listener.";
    };

    privatePort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port for the private WireGuard/loopback admin API and Dashboard listener.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 8081;
      description = "Internal loopback port for netbird-server.";
    };

    stunPort = lib.mkOption {
      type = lib.types.port;
      default = 3479;
      description = "Public UDP port for NetBird embedded STUN.";
    };

    acme = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Use automatic ACME certificates (set false in offline VM tests).";
    };

    acmeEmail = lib.mkOption {
      type = lib.types.str;
      default = "kalle.ahlstrom@iki.fi";
      description = "Contact email for security.acme DNS-01 certificates.";
    };

    adminAcmeEnvironmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Cloudflare DNS-01 environment file for the private admin domain cert (null uses Caddy internal TLS).";
    };

    disableGeoliteUpdate = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Disable automatic GeoLite2 database download (set true in offline VM tests).";
    };

    localAuthDisabled = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Disable local email/password login in Dex (enable only after an external IdP exists in SQLite).";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.netbird-server = {
      isSystemUser = true;
      group = "netbird-server";
      home = dataDir;
    };
    users.groups.netbird-server = { };

    services.netbird.server.dashboard = {
      enable = true;
      enableNginx = false;
      managementServer = "https://${cfg.adminDomain}";
      settings = {
        AUTH_AUTHORITY = "https://${cfg.domain}/oauth2";
        AUTH_CLIENT_ID = "netbird-dashboard";
        AUTH_AUDIENCE = "netbird-dashboard";
        AUTH_REDIRECT_URI = "/nb-auth";
        AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
        AUTH_SUPPORTED_SCOPES = "openid email profile";
        NETBIRD_TOKEN_SOURCE = "idToken";
        USE_AUTH0 = false;
      };
    };

    systemd.services.netbird-server = {
      description = "NetBird combined server (Management, Signal, Relay, STUN)";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        User = "netbird-server";
        Group = "netbird-server";
        StateDirectory = "netbird-server";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "netbird-server";
        RuntimeDirectoryMode = "0700";
        Restart = "on-failure";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ExecStart = "${lib.getExe pkgs.netbird-combined} --config ${runtimeConfig}";
      };

      preStart = ''
        umask 077
        if [ ! -s "${dataDir}/auth-secret" ]; then
          ${lib.getExe pkgs.openssl} rand -base64 32 > "${dataDir}/auth-secret"
        fi
        if [ ! -s "${dataDir}/store-encryption-key" ]; then
          ${lib.getExe pkgs.openssl} rand -base64 32 > "${dataDir}/store-encryption-key"
        fi

        AUTH_SECRET=$(tr -d '\n' < "${dataDir}/auth-secret")
        STORE_KEY=$(tr -d '\n' < "${dataDir}/store-encryption-key")

        cat > "${runtimeConfig}.tmp" <<EOF
        server:
          listenAddress: "127.0.0.1:${toString cfg.listenPort}"
          exposedAddress: "https://${cfg.domain}:443"
          stunPorts:
            - ${toString cfg.stunPort}
          metricsPort: 9091
          healthcheckAddress: "127.0.0.1:9000"
          logLevel: "info"
          logFile: "console"
          authSecret: "$AUTH_SECRET"
          dataDir: "${dataDir}"
          disableAnonymousMetrics: true
          disableGeoliteUpdate: ${lib.boolToString cfg.disableGeoliteUpdate}
          reverseProxy:
            trustedHTTPProxies:
              - "127.0.0.1/32"
              - "::1/128"
            trustedPeers:
              - "127.0.0.1/32"
              - "::1/128"
          auth:
            issuer: "https://${cfg.domain}/oauth2"
            signKeyRefreshEnabled: true
            localAuthDisabled: ${lib.boolToString cfg.localAuthDisabled}
            dashboardRedirectURIs:
              - "https://${cfg.adminDomain}/nb-auth"
              - "https://${cfg.adminDomain}/nb-silent-auth"
              - "http://localhost:${toString cfg.privatePort}/nb-auth"
              - "http://localhost:${toString cfg.privatePort}/nb-silent-auth"
            dashboardPostLogoutRedirectURIs:
              - "https://${cfg.adminDomain}/"
              - "http://localhost:${toString cfg.privatePort}/"
            cliRedirectURIs:
              - "http://localhost:53000/"
          store:
            engine: "sqlite"
            encryptionKey: "$STORE_KEY"
        EOF
        mv -f "${runtimeConfig}.tmp" "${runtimeConfig}"
      '';
    };

    security.acme = lib.mkIf useAdminDnsAcme {
      acceptTerms = true;
      defaults.email = cfg.acmeEmail;
      certs.${cfg.adminDomain} = {
        inherit (config.services.caddy) group;
        dnsProvider = "cloudflare";
        environmentFile = cfg.adminAcmeEnvironmentFile;
        reloadServices = [ "caddy.service" ];
      };
    };

    services.caddy = {
      enable = true;
      globalConfig = ''
        auto_https disable_redirects
      '';
      virtualHosts."${cfg.domain}" = {
        extraConfig = ''
          ${publicTlsBlock}

          @grpc {
            header Content-Type application/grpc*
            path /management.ManagementService/* /signalexchange.SignalExchange/*
          }
          handle @grpc {
            reverse_proxy h2c://127.0.0.1:${toString cfg.listenPort}
          }

          @public path /oauth2/* /relay*
          handle @public {
            reverse_proxy 127.0.0.1:${toString cfg.listenPort}
          }

          handle {
            respond "Forbidden" 403
          }
        '';
      };

      virtualHosts."${cfg.adminDomain}" = {
        extraConfig = ''
          ${adminTlsBlock}

          @private remote_ip ${lib.concatStringsSep " " cfg.privateAllowedCidrs}
          handle @private {
            ${privateHandlers dashboardDrv}
          }

          handle {
            respond "Forbidden" 403
          }
        '';
      };

      virtualHosts."http://:${toString cfg.privatePort}" = {
        extraConfig = ''
          bind 127.0.0.1 ${cfg.privateAddress}

          ${privateHandlers localDashboardDrv}
        '';
      };
    };

    # Ensure Caddy waits for wg-outer (and the DNS-01 cert when enabled) before starting.
    systemd.services.caddy = {
      after = [
        "wireguard-wg-outer.service"
      ]
      ++ lib.optionals useAdminDnsAcme [ "acme-${cfg.adminDomain}.service" ];
      wants = [
        "wireguard-wg-outer.service"
      ]
      ++ lib.optionals useAdminDnsAcme [ "acme-${cfg.adminDomain}.service" ];
    };

    networking.firewall = {
      allowedTCPPorts = [ 443 ];
      allowedUDPPorts = [ cfg.stunPort ];
      interfaces.wg-outer.allowedTCPPorts = [ cfg.privatePort ];
    };
  };
}
