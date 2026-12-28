# Declarative Home Assistant service behind nginx TLS.
# configuration.yaml is owned by Nix; UI-managed integrations, ZHA mesh state,
# users, and tokens live in `${configDir}/.storage` and `zigbee.db`.
{
  config,
  lib,
  ...
}:
let
  cfg = config.local.homeAssistant;
  # Components audited on ha.kalski.xyz; all are packaged in nixpkgs.
  defaultComponents = [
    "airthings"
    "androidtv_remote"
    "backup"
    "bluetooth"
    "cast"
    "default_config"
    "denonavr"
    "dhcp"
    "go2rtc"
    "google_translate"
    "heos"
    "homeassistant_sky_connect"
    "mcp_server"
    "met"
    "mobile_app"
    "radio_browser"
    "samsungtv"
    "shopping_list"
    "smartthings"
    "ssdp"
    "usb"
    "webhook"
    "zeroconf"
    "zha"
  ];
in
{
  options.local.homeAssistant = {
    enable = lib.mkEnableOption "Home Assistant behind nginx TLS";

    hostName = lib.mkOption {
      type = lib.types.str;
      default = "ha.kalski.xyz";
      description = "Public/LAN hostname served by nginx for Home Assistant.";
    };

    acmeHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "ha.kalski.xyz";
      description = "security.acme certificate name used by the nginx vhost; null disables useACMEHost.";
    };

    configDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/hass";
      description = "Mutable state directory for Home Assistant (.storage, zigbee.db, recorder).";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8123;
      description = "Loopback HTTP port Home Assistant binds to behind nginx.";
    };

    locationName = lib.mkOption {
      type = lib.types.str;
      default = "Home";
      description = "Home Assistant location name.";
    };

    timeZone = lib.mkOption {
      type = lib.types.str;
      default = "Europe/Helsinki";
      description = "Home Assistant local time zone.";
    };

    extraComponents = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = defaultComponents;
      description = "Home Assistant integrations packaged into the Python environment.";
    };

    extraConfig = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra top-level settings merged into services.home-assistant.config.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.home-assistant = {
      enable = true;
      inherit (cfg) configDir extraComponents;
      config = lib.recursiveUpdate {
        homeassistant = {
          name = cfg.locationName;
          unit_system = "metric";
          time_zone = cfg.timeZone;
          internal_url = "https://${cfg.hostName}";
          external_url = "https://${cfg.hostName}";
        };
        default_config = { };
        http = {
          server_host = "127.0.0.1";
          server_port = cfg.port;
          use_x_forwarded_for = true;
          trusted_proxies = [
            "127.0.0.1"
            "::1"
          ];
        };
        automation = "!include automations.yaml";
        script = "!include scripts.yaml";
        scene = "!include scenes.yaml";
        recorder = {
          purge_keep_days = 30;
        };
      } cfg.extraConfig;
    };

    # Seed empty YAML include targets on first boot without overwriting restored or UI-edited files.
    systemd.tmpfiles.rules = [
      "d ${cfg.configDir} 0750 hass hass -"
      "f ${cfg.configDir}/automations.yaml 0640 hass hass - []"
      "f ${cfg.configDir}/scripts.yaml 0640 hass hass - {}"
      "f ${cfg.configDir}/scenes.yaml 0640 hass hass - []"
    ];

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
          proxyPass = "http://127.0.0.1:${toString cfg.port}";
          proxyWebsockets = true;
          extraConfig = ''
            proxy_buffering off;
          '';
        };
      };
    };

    networking.firewall = {
      allowedTCPPorts = [
        80
        443
      ];
      # mDNS for Zeroconf / Google Cast / local media player discovery.
      allowedUDPPorts = [ 5353 ];
    };
  };
}
