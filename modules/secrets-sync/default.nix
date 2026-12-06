# Syncs and decrypts host secrets from the private SOPS Git repository using the host's
# SSH host key, mirroring Flux's GitRepository model so kahlstrm/config stays publicly
# evaluable without private flake inputs. See docs/design/secrets.md.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.local.secretsSync;
  package = pkgs.callPackage ./package.nix { };

  secretSubmodule = lib.types.submodule (
    { name, ... }:
    {
      options = {
        source = lib.mkOption {
          type = lib.types.str;
          description = "Relative path inside the secrets repository to the SOPS-encrypted file.";
        };
        format = lib.mkOption {
          type = lib.types.str;
          default = "binary";
          description = "SOPS input/output format (e.g. binary, yaml, json, dotenv).";
        };
        owner = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Owner user for the decrypted secret file.";
        };
        group = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Owner group for the decrypted secret file.";
        };
        mode = lib.mkOption {
          type = lib.types.str;
          default = "0400";
          description = "Octal file mode for the decrypted secret file.";
        };
        reloadUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Systemd units to try-reload-or-restart when this secret changes.";
        };
        path = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default = "${cfg.outputDir}/${name}";
          description = "Path where the decrypted secret is placed.";
        };
      };
    }
  );

  configFile = pkgs.writeText "secrets-sync.json" (
    builtins.toJSON {
      inherit (cfg)
        repository
        branch
        repoDir
        outputDir
        sshKeyFile
        ;
      gitBin = lib.getExe pkgs.git;
      sshBin = lib.getExe pkgs.openssh;
      sopsBin = lib.getExe pkgs.sops;
      systemctlBin = "${pkgs.systemd}/bin/systemctl";
      secrets = lib.mapAttrsToList (name: spec: {
        inherit name;
        inherit (spec)
          source
          format
          owner
          group
          mode
          reloadUnits
          ;
      }) cfg.secrets;
    }
  );
in
{
  options.local.secretsSync = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.secrets != { };
      description = "Enable host-side syncing and decryption of SOPS-encrypted secrets.";
    };
    repository = lib.mkOption {
      type = lib.types.str;
      default = "ssh://git@github.com/kahlstrm/secrets";
      description = "SSH Git URL of the private secrets repository.";
    };
    branch = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "Branch to track in the secrets repository.";
    };
    sshKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/ssh/ssh_host_ed25519_key";
      description = "Host SSH private key used both as the read-only Git deploy key and SOPS age identity.";
    };
    repoDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/secrets-repo";
      description = "Root-only local checkout of the secrets repository (also used for offline fallback).";
    };
    outputDir = lib.mkOption {
      type = lib.types.str;
      default = "/run/secrets";
      description = "Runtime directory (ramfs) where decrypted secrets are placed.";
    };
    interval = lib.mkOption {
      type = lib.types.str;
      default = "10min";
      description = "How often to poll the secrets repository for updates.";
    };
    secrets = lib.mkOption {
      type = lib.types.attrsOf secretSubmodule;
      default = { };
      description = "Declared secrets to decrypt from the repository.";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.ssh.knownHosts."github.com".publicKey =
      lib.mkDefault "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    systemd.services.secrets-sync = {
      description = "Sync and decrypt host secrets from the private secrets repository";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      restartTriggers = [ configFile ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe package} ${configFile}";
        UMask = "0077";
      };
    };

    systemd.timers.secrets-sync = {
      description = "Periodically sync host secrets";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnUnitActiveSec = cfg.interval;
        RandomizedDelaySec = "1m";
        Unit = "secrets-sync.service";
      };
    };
  };
}
