# A T3 environment on this host's own address, with its own disk space (docs/design/pannu.md).
{
  config,
  currentSystemUser,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.local.t3Host;
  directory = dirOf cfg.image;
in
{
  options.local.t3Host = {
    enable = lib.mkEnableOption "the T3 host";
    hostName = lib.mkOption {
      type = lib.types.str;
      description = "Name the environment is served at.";
    };
    certificate = lib.mkOption {
      type = lib.types.str;
      description = "ACME certificate that covers hostName.";
    };
    allowedNetworks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Networks that may open the address.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      description = "Loopback port the environment listens on.";
    };
    image = lib.mkOption {
      type = lib.types.path;
      description = "Disk image that holds the environment's files.";
    };
    size = lib.mkOption {
      type = lib.types.str;
      description = "Space reserved for the image when it is created.";
    };
    mountPoint = lib.mkOption {
      type = lib.types.path;
      default = "/srv/t3-host";
      description = "Where the image is mounted.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.t3-host-disk = {
      description = "Create and check the T3 host's disk image";
      unitConfig.RequiresMountsFor = dirOf directory;
      path = [
        pkgs.e2fsprogs
        pkgs.util-linux
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      # A deploy must not check the image while it is mounted.
      restartIfChanged = false;
      script = ''
        # Another user may be able to write next to the directory, so refuse one root did not make.
        if mkdir ${directory} 2>/dev/null; then
          chown root:root ${directory}
          # Five digits also clear a set-group-ID bit from the parent.
          chmod 00700 ${directory}
        fi
        if [ -L ${directory} ] || [ "$(stat -c %U:%a ${directory})" != root:700 ]; then
          echo "${directory} is not a private directory of root" >&2
          exit 1
        fi
        if [ ! -e ${cfg.image} ]; then
          rm -f ${cfg.image}.new
          truncate --size=${cfg.size} ${cfg.image}.new
          # Formatting now, instead of after the first mount, leaves nothing that gives space back later.
          mkfs.ext4 -q -m 0 \
            -E "lazy_itable_init=0,root_owner=$(id -u ${currentSystemUser}):$(id -g ${currentSystemUser}),root_perms=0700" \
            ${cfg.image}.new
          fallocate -l ${cfg.size} ${cfg.image}.new
          sync ${cfg.image}.new
          mv ${cfg.image}.new ${cfg.image}
        elif ! findmnt --mountpoint ${cfg.mountPoint} >/dev/null; then
          # Exit status 1 means that e2fsck repaired the filesystem.
          e2fsck -p ${cfg.image} || [ $? -eq 1 ]
        fi
      '';
    };

    fileSystems.${cfg.mountPoint} = {
      device = cfg.image;
      fsType = "ext4";
      noCheck = true;
      options = [
        "loop"
        "nofail"
        "nodev"
        "nosuid"
        # Trimming would give the reserved space back.
        "X-fstrim.notrim"
        "x-systemd.requires=t3-host-disk.service"
      ];
    };

    # Start the user's services at boot, without a login.
    users.users.${currentSystemUser}.linger = true;

    # The program and its start script are installed by hand and stay out of this repository.
    systemd.user.services.t3-host = {
      description = "T3 host";
      wantedBy = [ "default.target" ];
      unitConfig = {
        ConditionUser = currentSystemUser;
        ConditionPathExists = "%h/.local/share/t3-host/run";
        StartLimitIntervalSec = 0;
      };
      environment = {
        T3_HOST_DIRECTORY = cfg.mountPoint;
        T3_HOST_PORT = toString cfg.port;
        T3_HOST_URL = "https://${cfg.hostName}";
      };
      serviceConfig = {
        Type = "notify";
        # The disk can be mounted later than the user's services start.
        ExecStartPre = "${pkgs.util-linux}/bin/mountpoint -q ${cfg.mountPoint}";
        ExecStart = "%h/.local/share/t3-host/run";
        Restart = "on-failure";
        RestartSec = 2;
        RestartSteps = 5;
        RestartMaxDelaySec = 60;
        # Exit 4 signals an unfinished shutdown save; do not restart over it.
        RestartPreventExitStatus = 4;
        # The start script stops its programs in order; do not cut off graceful saves.
        KillMode = "mixed";
        TimeoutStopSec = "infinity";
        MemoryMax = "20G";
        OOMScoreAdjust = 300;
      };
    };

    services.nginx.virtualHosts.${cfg.hostName} = {
      forceSSL = true;
      useACMEHost = cfg.certificate;
      extraConfig = ''
        ${lib.concatMapStrings (network: "allow ${network};\n") cfg.allowedNetworks}deny all;
        access_log off;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString cfg.port}";
        proxyWebsockets = true;
        extraConfig = ''
          proxy_read_timeout 3600s;
          proxy_send_timeout 3600s;
        '';
      };
    };
  };
}
