{
  currentSystemUser,
  inputs,
  lib,
  pkgs,
  config,
  ...
}:
let
  acmeMail = "kalle.ahlstrom@iki.fi";
  acmeHost = "zima.kalski.xyz";
  stateDir = "/mnt/data/media/.state/nixarr";
  cloudflareEnvPath = "${inputs.secrets}/hosts/zima/cloudflare.env";
  hasCloudflareEnv = builtins.pathExists cloudflareEnvPath;
  cloudflareEnvFile =
    if hasCloudflareEnv then
      config.sops.secrets."cloudflare-env".path
    else
      "/data/.secret/cloudflare.env";
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware/zima.nix
    ../modules/ops-deploy.nix
    ../modules/amp-runner.nix
    ../modules/state-snapshot.nix
    ../modules/backup.nix
    ../modules/backup-credentials.nix
    ../modules/netbird-client
    (import ../modules/nixarr.nix {
      inherit acmeMail acmeHost stateDir;
      mediaDir = "/mnt/data/media";
      wgConf = "/data/.secret/wg.conf";
      peerPort = 3666;
    })
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Headless: an emergency shell nobody can reach needs a physical power cycle, so boot on
  # instead and leave the failure visible over ssh.
  systemd.enableEmergencyMode = false;

  services.fwupd.enable = true;

  # Enable networking
  networking.networkmanager.enable = true;
  services.tailscale.enable = true;
  services.tailscale.extraUpFlags = [
    "--login-server=https://head.kalski.xyz"
    "--advertise-tags=tag:https"
  ];
  services.tailscale.extraSetFlags = [
    "--accept-dns=false"
  ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  local.netbirdClient.enable = true;

  # OpenSSH for remote administration
  services.openssh.enable = true;
  local.opsDeploy.enable = true;
  # Amp threads deploy and debug zima through this runner
  # (docs/design/agents.md). Its access key is zima's own;
  # a maintainer installs it once, as root on zima, and pastes the key followed by Ctrl-D:
  #   install -d -m 0700 /etc/credstore.encrypted && systemd-creds encrypt --name=amp-runner.token - /etc/credstore.encrypted/amp-runner.token
  # and then deploys main with `make deploy-zima`. The runner starts during that deploy, or
  # later with `systemctl start amp-runner`. Before deploying 26.11 (Jellyfin 12 / Seerr 3.5),
  # convert their state directories to subvolumes and run state-snapshot.service.
  local.ampRunner = {
    enable = true;
    readOnlyUnits = [ "jellyfin-plugins.service" ];
  };
  # Jellyfin's and Seerr's state before a one-way migration, such as Jellyfin's database
  # upgrades. Both directories are their own subvolumes, converted as modules/state-snapshot.nix
  # describes, so snapshots never pin deleted media.
  local.stateSnapshot = {
    enable = true;
    name = "jellyfin";
    directory = "/mnt/data/.snapshots";
    subvolumes = [
      "${stateDir}/jellyfin"
      "${stateDir}/jellyseerr"
    ];
    services = [
      "jellyfin.service"
      "seerr.service"
    ];
  };
  # zima holds the local backup repository, on its system disk rather than the media array,
  # and checks both repositories (modules/backup.nix, docs/backups.md). poenttoe cannot reach
  # it, so its snapshots are copied down from off-site.
  local.backup = {
    enable = true;
    drop.enable = true;
    server = {
      enable = true;
      sources = [
        "zima"
        "pannu"
        "poenttoe"
      ];
      mirrorHosts = [ "poenttoe" ];
      dropHosts = [
        "zima"
        "pannu"
      ];
    };
    paths = [
      stateDir
      # The VPN and DNS credentials, which live nowhere else.
      "/data/.secret"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_rsa_key"
    ];
    # Caches, logs and metadata the apps download again.
    exclude = [
      "${stateDir}/jellyfin/cache"
      "${stateDir}/jellyfin/log"
      "${stateDir}/jellyfin/data/metadata"
      "${stateDir}/jellyfin/data/transcodes"
      "${stateDir}/*/logs"
      "${stateDir}/*/MediaCover"
    ];
  };
  # The cluster's Prometheus scrapes the backup checks' metrics (platform/observability);
  # pod traffic leaves from a Kuberack node's address. IPv4 only, as on pannu.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s 10.10.10.0/24 -p tcp --dport 9100 -j nixos-fw-accept
  '';
  # Lists Jellyfin's installed plugins into the journal, as amp cannot read Jellyfin's state.
  systemd.services.jellyfin-plugins = {
    description = "List Jellyfin's plugins";
    serviceConfig = {
      Type = "oneshot";
      User = config.services.jellyfin.user;
      ExecStart = "${pkgs.coreutils}/bin/ls -la --time-style=long-iso ${config.services.jellyfin.dataDir}/plugins";
      ProtectSystem = "strict";
      PrivateNetwork = true;
    };
  };

  # Set your time zone.
  time.timeZone = "UTC";

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    description = "Kalle Ahlstrom";
    extraGroups = [
      "docker"
      "networkmanager"
      "wheel"
    ];
  };

  environment.systemPackages = with pkgs; [ btrfs-progs ];

  sops.secrets."cloudflare-env" = lib.mkIf hasCloudflareEnv {
    sopsFile = cloudflareEnvPath;
    format = "binary";
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = acmeMail;
    certs."zima.kalski.xyz" = {
      inherit (config.services.nginx) group;
      domain = acmeHost;
      dnsProvider = "cloudflare";
      environmentFile = cloudflareEnvFile;
      extraDomainNames = [ "*.${acmeHost}" ];
    };
    certs."jet.kalski.xyz" = {
      domain = "jet.kalski.xyz";
      dnsProvider = "cloudflare";
      environmentFile = cloudflareEnvFile;
      # Need to setup host root SSH-key and add public key to jetKVM for this to work
      # Settings -> Advanced
      # Developer Mode on
      # Then add key to "SSH Public key" list
      postRun = ''
        ${pkgs.openssh}/bin/ssh root@jet.kalski.xyz "mkdir -p /userdata/jetkvm/tls"
        cat fullchain.pem | ${pkgs.openssh}/bin/ssh root@jet.kalski.xyz "cat > /userdata/jetkvm/tls/user-defined.crt"
        cat key.pem | ${pkgs.openssh}/bin/ssh root@jet.kalski.xyz "cat > /userdata/jetkvm/tls/user-defined.key"
        ${pkgs.openssh}/bin/ssh root@jet.kalski.xyz "sed -i 's/\"tls_mode\": \"\"/\"tls_mode\": \"custom\"/' /userdata/kvm_config.json"
        ${pkgs.openssh}/bin/ssh root@jet.kalski.xyz "sh -c 'sleep 1; sync; reboot' </dev/null >/dev/null 2>&1 &"
      '';
    };
  };

  system.stateVersion = "25.05"; # Did you read the comment?
}
