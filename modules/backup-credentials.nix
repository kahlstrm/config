# The backup credentials (modules/backup.nix) from the private secrets repository's backup/
# directory, encrypted to every host that backs up and the recovery key. secrets-sync fetches
# and decrypts them with the host's SSH host key. See docs/design/secrets.md.
{
  config,
  lib,
  ...
}:
let
  files = {
    passwordFile = "password";
    sshKeyFile = "ssh-key";
    offsiteRepositoryFile = "offsite";
  };
  afterSync = {
    after = [ "secrets-sync.service" ];
    wants = [ "secrets-sync.service" ];
  };
in
{
  imports = [ ./secrets-sync ];

  local.secretsSync.secrets = lib.mapAttrs' (
    _: name:
    lib.nameValuePair "backup-${name}" {
      source = "backup/${name}";
      format = "binary";
    }
  ) files;

  local.backup.credentials = lib.mapAttrs (
    _: name: config.local.secretsSync.secrets."backup-${name}".path
  ) files;

  systemd.services = lib.mkMerge [
    (lib.mkIf config.local.backup.enable {
      backup = afterSync;
    })
    (lib.mkIf (config.local.backup.enable && config.local.backup.server.enable) {
      backup-mirror = afterSync;
      backup-check = afterSync;
      backup-restore-check = afterSync;
      backup-prune = afterSync;
    })
  ];
}
