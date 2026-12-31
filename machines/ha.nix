{
  config,
  currentSystemUser,
  inputs,
  lib,
  personalEmail,
  pkgs,
  resolvedModules,
  ...
}:
let
  cloudflareEnvPath = "${inputs.secrets}/hosts/ha/cloudflare.env";
  hasCloudflareEnv = builtins.pathExists cloudflareEnvPath;
  cloudflareEnvFile =
    if hasCloudflareEnv then
      config.sops.secrets."cloudflare-env".path
    else
      "/var/lib/secrets/cloudflare.env";
in
{
  imports = [
    ./hardware/ha.nix
    resolvedModules.nixos-hardware.raspberry-pi-5
    ../modules/backup.nix
    ../modules/backup-credentials.nix
    ../modules/home-assistant.nix
    ../modules/unifi.nix
    ../modules/radxa-sata-oled
  ];

  # Headless: an emergency shell nobody can reach needs a physical power cycle, so boot on
  # instead and leave the failure visible over ssh.
  systemd.enableEmergencyMode = false;

  networking.networkmanager.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  local.homeAssistant = {
    enable = true;
    hostName = "ha.kalski.xyz";
    acmeHost = "ha.kalski.xyz";
  };

  local.unifi = {
    enable = true;
    hostName = "unifi.kalski.xyz";
    acmeHost = "ha.kalski.xyz";
    maximumJavaHeapSize = 1024;
  };

  local.radxaSataOled = {
    enable = true;
    device = "/dev/i2c-1";
    address = "0x3c";
    height = 32;
  };

  # Back up Home Assistant state (modules/backup.nix takes online SQLite copies of
  # home-assistant_v2.db and zigbee.db), UniFi .unf autobackups and config (excluding live
  # MongoDB WiredTiger files), and SSH host keys nightly to zima and the Storage Box.
  local.backup = {
    enable = true;
    paths = [
      "/var/lib/hass"
      "/var/lib/unifi/data"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_rsa_key"
    ];
    exclude = [
      "/var/lib/hass/tts"
      "/var/lib/hass/deps"
      "/var/lib/hass/home-assistant.log*"
      "/var/lib/unifi/data/db"
      "/var/lib/unifi/data/db/**"
    ];
  };

  sops.secrets."cloudflare-env" = lib.mkIf hasCloudflareEnv {
    sopsFile = cloudflareEnvPath;
    format = "binary";
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = personalEmail;
    certs."ha.kalski.xyz" = {
      inherit (config.services.nginx) group;
      domain = "ha.kalski.xyz";
      extraDomainNames = [ "unifi.kalski.xyz" ];
      dnsProvider = "cloudflare";
      environmentFile = cloudflareEnvFile;
    };
  };

  time.timeZone = "UTC";

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    description = "Kalle Ahlstrom";
    extraGroups = [
      "i2c"
      "networkmanager"
      "wheel"
    ];
  };

  environment.systemPackages = with pkgs; [ i2c-tools ];

  system.stateVersion = "26.11";
}
