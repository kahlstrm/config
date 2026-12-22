{
  pkgs,
  currentSystemUser,
  inputs,
  lib,
  config,
  resolvedModules,
  ...
}:

let
  sshKeys = import ../lib/ssh-keys.nix;
  bambuddyPort = 8180;
  bambuddySlicerPort = 3001;
  bambuddyFailureDetectionPort = 3333;
  cloudflareEnvPath = "${inputs.secrets}/hosts/pannu/cloudflare.env";
  hasCloudflareEnv = builtins.pathExists cloudflareEnvPath;
  cloudflareEnvFile =
    if hasCloudflareEnv then
      config.sops.secrets."cloudflare-env".path
    else
      "/var/lib/secrets/cloudflare.env";
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware/pannu.nix
    ../modules/remote-builder.nix
    ../modules/agents
    ../modules/amp-runner.nix
    ../modules/t3-host.nix
    ../modules/backup.nix
    ../modules/backup-credentials.nix
    ../modules/netbird-client

    resolvedModules.jovian
    (import ../modules/bambuddy.nix {
      port = bambuddyPort;
      slicerPort = bambuddySlicerPort;
      failureDetectionPort = bambuddyFailureDetectionPort;
    })
    (import ../modules/steam-machine.nix {
      hasAmdGPU = true;
      adminUsers = [ currentSystemUser ];
    })
    (import ../modules/sunshine.nix {
      hostname = "sunshine.p.kalski.xyz";
      acmeHost = "p.kalski.xyz";
    })
    (import ../modules/lact.nix {
      hasAmdGPU = true;
      adminUser = "steam-machine";
    })
  ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Use latest kernel.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  # The IOMMU lets a device be passed through to a VM, such as the GPU to the agents VM. Passthrough mode keeps
  # the devices the host itself uses out of its translation
  boot.kernelParams = [
    "amd_iommu=on"
    "iommu=pt"
  ];
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # State Git cannot rebuild, to zima and off-site (modules/backup.nix).
  local.backup = {
    enable = true;
    drop.enable = true;
    paths = [
      # Bambuddy runs with DynamicUser, so /var/lib/bambuddy is a symlink to this.
      "/var/lib/private/bambuddy"
      # Legacy local secrets directory (kept in backups until /var/lib/secrets/cloudflare.env is retired post-sops-nix cutover).
      "/var/lib/secrets"
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_rsa_key"
    ];
    exclude = [ "/var/lib/private/bambuddy/logs" ];
  };

  local.t3Host = {
    enable = true;
    hostName = "t3-host.p.kalski.xyz";
    certificate = "p.kalski.xyz";
    # The home LAN and the VPNs.
    allowedNetworks = [
      "10.1.1.0/24"
      "100.64.0.0/10"
    ];
    port = 8190;
    image = "/mnt/games/.t3-host/disk.img";
    size = "500GiB";
  };

  local.remoteBuilder = {
    enable = true;
    authorizedKeys = sshKeys.builders.pannu;
  };

  # Keep the generic VM template from starting the retired guest.
  systemd.units."microvm@ops.service".enable = false;
  local.agentVMs =
    let
      agents = import ../modules/agents/vm/settings.nix;
      network = settings: {
        inherit (settings.network)
          interface
          hostAddress
          guestAddress
          prefixLength
          ;
      };
    in
    {
      agents = {
        inherit (agents) cores memoryMiB;
        # The first VM's units predate multiple VMs; renaming them would restart it on switch.
        unitPrefix = "agent";
        proxyHost = "t3.p.kalski.xyz";
        acmeHost = "p.kalski.xyz";
        network = network agents;
        inherit (agents) allowedServices;
      };
    };
  # Build the agents system from main and serve it to the guest.
  local.agentVMCache = {
    enable = true;
    tls.useACMEHost = "p.kalski.xyz";
  };
  # Builds, including that warm-up, yield to games and the agent VMs.
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";
  # Runner and cache builds can fill the disk between weekly collections; collect dead paths
  # during a build once free space drops below min-free.
  nix.settings = {
    min-free = 20 * 1024 * 1024 * 1024;
    max-free = 60 * 1024 * 1024 * 1024;
  };
  systemd.services.docker-image-prune = {
    description = "Prune dangling Docker images created over 30 days ago";
    requires = [ "docker.service" ];
    after = [ "docker.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe config.virtualisation.docker.package} image prune --force --filter until=720h";
    };
  };
  systemd.timers.docker-image-prune = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
    };
  };

  # Only the active guest counts toward the budget.
  local.agentVMDiskBudgetMiB = 300 * 1024;
  systemd.services."microvm@agents".unitConfig.RequiresMountsFor = [ "/mnt/agents" ];
  systemd.services."microvm@agents".requires = [ "agent-storage.service" ];
  systemd.services.agent-storage = {
    requires = [ "mnt-agents.mount" ];
    after = [ "mnt-agents.mount" ];
    before = [
      "microvm@agents.service"
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/install -d -m 0750 -o microvm -g kvm /mnt/agents
    '';
  };
  # firmware updater
  services.fwupd.enable = true;

  users.groups.kahlstrm = { };
  users.users.${currentSystemUser} = {
    # hide user from login
    isSystemUser = true;
    isNormalUser = lib.mkForce false;
    group = "kahlstrm";
    description = "Kalle Ahlstrom";
    extraGroups = [
      "networkmanager"
      "wheel"
      "dialout"
    ];
    packages = with pkgs; [
      btop-rocm
    ];
  };

  environment.systemPackages = with pkgs; [
    rocmPackages.rocm-smi
  ];

  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
  # Keep resolvconf when networkd is enabled for the agent VM tap.
  services.resolved.enable = false;
  services.tailscale.enable = true;
  services.tailscale.extraUpFlags = [
    "--login-server=https://head.kalski.xyz"
    "--advertise-tags=tag:ark"
  ];
  services.tailscale.extraSetFlags = [
    "--accept-dns=false"
  ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
  local.netbirdClient.enable = true;

  # Set your time zone.
  time.timeZone = "UTC";
  # The Steam session's player is in Helsinki
  jovian.steam.environment.TZ = "Europe/Helsinki";

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Select internationalisation properties.
  # i18n.defaultLocale = "en_US.UTF-8";
  # console = {
  #   font = "Lat2-Terminus16";
  #   keyMap = "us";
  #   useXkbConfig = true; # use xkb.options in tty.
  # };

  security.rtkit.enable = true;
  # Enable sound.
  services.pipewire = {
    enable = true;
    pulse.enable = true;
  };

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;

  # need to wait for 6.4.0+ rocm packages
  # services.ollama = {
  #   enable = true;
  #   host = "0.0.0.0";
  #   openFirewall = true;
  #   acceleration = "rocm";
  #   environmentVariables = {
  #     OLLAMA_FLASH_ATTENTION = "1";
  #     # currently not working for Gemma3 https://github.com/ggml-org/llama.cpp/issues/12352#issuecomment-2727452955
  #     # OLLAMA_KV_CACHE_TYPE = "q8_0";
  #   };
  #   home = "/var/lib/ollama";
  # };

  sops.secrets."cloudflare-env" = lib.mkIf hasCloudflareEnv {
    sopsFile = cloudflareEnvPath;
    format = "binary";
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = "kalle.ahlstrom@iki.fi";
    certs."p.kalski.xyz" = {
      inherit (config.services.nginx) group;
      domain = "p.kalski.xyz";
      dnsProvider = "cloudflare";
      environmentFile = cloudflareEnvFile;
      extraDomainNames = [ "*.p.kalski.xyz" ];
    };
  };
  # The cluster's Prometheus scrapes this from a Kuberack node's address to watch
  # contention between games and the agent VMs (docs/design/agents.md).
  services.prometheus.exporters.node.enable = true;
  # IPv4 only: the module's firewallFilter also goes to ip6tables.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s 10.10.10.0/24 -p tcp --dport 9100 -j nixos-fw-accept
  '';
  services.iperf3.enable = true;
  services.iperf3.openFirewall = true;
  services.nginx = {
    enable = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;

    virtualHosts = {
      "ollama.p.kalski.xyz" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:11434";
          proxyWebsockets = true;
        };
        forceSSL = true;
        useACMEHost = "p.kalski.xyz";
      };

      "bambuddy.p.kalski.xyz" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString bambuddyPort}";
          proxyWebsockets = true;
        };
        forceSSL = true;
        useACMEHost = "p.kalski.xyz";
      };

      "p.kalski.xyz" = {
        # Send unmatched hostnames to the redirect instead of the first application.
        default = true;
        locations."/" = {
          return = "301 https://kahlstrm.xyz";
        };
        forceSSL = true;
        useACMEHost = "p.kalski.xyz";
      };
    };
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  system.stateVersion = "25.05"; # Did you read the comment?
}
