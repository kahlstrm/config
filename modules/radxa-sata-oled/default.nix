{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.local.radxaSataOled;
  pkg = pkgs.callPackage ./package.nix { };
in
{
  options.local.radxaSataOled = {
    enable = lib.mkEnableOption "SSD1306 I2C OLED status daemon for the Radxa SATA HAT Top Board";

    device = lib.mkOption {
      type = lib.types.str;
      default = "/dev/i2c-1";
      description = "Linux I2C bus device connected to the SSD1306 OLED.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "0x3c";
      description = "7-bit I2C address of the SSD1306 OLED controller.";
    };

    height = lib.mkOption {
      type = lib.types.enum [
        32
        64
      ];
      default = 32;
      description = "Display pixel height (32 for Radxa SATA HAT Top Board, 64 for 128x64 panels).";
    };

    interval = lib.mkOption {
      type = lib.types.str;
      default = "5s";
      description = "Duration each status page stays on screen before cycling.";
    };

    units = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "home-assistant"
        "unifi"
      ];
      description = "Systemd service names shown on the service-health OLED page.";
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.i2c.enable = true;

    systemd.services.radxa-sata-oled = {
      description = "Radxa SATA HAT SSD1306 OLED status display";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];

      serviceConfig = {
        ExecStart = lib.escapeShellArgs ([
          (lib.getExe pkg)
          "-device"
          cfg.device
          "-addr"
          cfg.address
          "-height"
          (toString cfg.height)
          "-interval"
          cfg.interval
          "-units"
          (lib.concatStringsSep "," cfg.units)
        ]);
        Restart = "on-failure";
        RestartSec = "10s";

        DynamicUser = true;
        SupplementaryGroups = [ "i2c" ];
        DevicePolicy = "closed";
        DeviceAllow = [ "${cfg.device} rw" ];

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ProtectControlGroups = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
      };
    };
  };
}
