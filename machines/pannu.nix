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
    ../modules/ops-deploy.nix
    ../modules/amp-runner.nix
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

  local.remoteBuilder = {
    enable = true;
    authorizedKeys = sshKeys.builders.pannu;
  };

  local.agentVMs =
    let
      agents = import ../modules/agents/vm/settings.nix;
      ops = import ../modules/agents/vm/ops-settings.nix;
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
        cores = 8;
        memoryMiB = 16384;
        # The first VM's units predate multiple VMs; renaming them would restart it on switch.
        unitPrefix = "agent";
        proxyHost = "t3.p.kalski.xyz";
        acmeHost = "p.kalski.xyz";
        network = network agents;
        allowedServices = agents.allowedServices // {
          # The T3 link to ops. Host-only for now, so the agents boot image stays unchanged.
          ops-t3 = {
            address = ops.network.guestAddress;
            tcpPorts = [ ops.t3Port ];
          };
        };
      };
      ops = {
        cores = 2;
        memoryMiB = 4096;
        # The wildcard *.p.kalski.xyz certificate and DNS record cover this name.
        proxyHost = "t3-ops.p.kalski.xyz";
        acmeHost = "p.kalski.xyz";
        network = network ops;
        inherit (ops) allowedServices;
        allowedClients.agents.tcpPorts = [ ops.t3Port ];
        # A pannu deploy boots ops' new image at once, ending ops' running sessions. Its image
        # embeds the commit, so every deploy of a new main restarts it.
        restartOnSwitch = true;
      };
    };
  # pannu builds both VMs' systems from main and serves them; ops is too small to build T3 Code.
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
  # Ops deploys merged main here and boots the VM images that stages; from its tap address
  # no other account may log in.
  local.opsDeploy = {
    enable = true;
    restartableVMs = lib.attrNames config.local.agentVMs;
    exclusiveFrom = [ (import ../modules/agents/vm/ops-settings.nix).network.guestAddress ];
  };
  # Amp threads deploy pannu from merged main and debug it through this runner, beside ops'
  # path (docs/design/agents.md). Its access key is
  # installed by hand into /etc/credstore.encrypted/amp-runner.token. It is the account's one
  # token, and the agents VM's runner gets it from there too (modules/agents/vm/host.nix).
  local.ampRunner.enable = true;
  # The runner may not stop or restart ops, nor what ops requires or is part of through its
  # template; ops restarts only when a deploy changes its image. The agents VM's firewall
  # stays up too.
  local.ampRunner.protectedUnits = [
    "microvm@ops.service"
    "microvm-tap-interfaces@ops.service"
    "microvm-macvtap-interfaces@ops.service"
    "microvm-pci-devices@ops.service"
    "microvm-virtiofsd@ops.service"
    "microvm-set-booted@ops.service"
    "agent-ops-network.service"
    "agent-network.service"
    "agent-storage.service"
  ];
  # Break-glass read-only cluster access while the klusse runner is down
  # (docs/design/agents.md). The token is
  # encrypted to pannu's host key alone, so nothing else decrypts it; to rotate, write it anew.
  # Enroll from the repository root once Flux has applied the break-glass-reader Secret:
  #   token=$(kubectl --context=admin@klusse --namespace=agent-debug get secret break-glass-reader-token --output=go-template='{{.data.token | base64decode}}') &&
  #     nix run nixpkgs#age -- --encrypt --recipient "$(nix eval --raw --file lib/ssh-keys.nix 'hosts."p.kalski.xyz"')" --output secrets/amp-runner-kubernetes-token.age <<< "$token"
  # Commit the file and deploy pannu. Delete the file and deploy to revoke it from pannu, and
  # recreate the Secret to invalidate the token itself.
  age.secrets = lib.optionalAttrs (builtins.pathExists ../secrets/amp-runner-kubernetes-token.age) {
    amp-runner-kubernetes-token = {
      file = ../secrets/amp-runner-kubernetes-token.age;
      owner = "amp";
      group = "amp";
      mode = "0400";
    };
  };
  local.ampRunner.kubernetesTokenFile = config.age.secrets.amp-runner-kubernetes-token.path or null;
  # Both VMs keep their disks on the agents partition, ops in its own directory.
  # The 341 GiB partition had 99 GiB free with agents' 240 GiB and ops' 18 GiB reserved
  # (2026-11-03), so fully allocating ops' 30 GiB still leaves well over 50 GiB free. On
  # 2026-11-23 it had 131 GiB free, of which the VMs' volumes, not yet reserved in full, may
  # still take about 78 GiB; the runner below uses the rest.
  local.agentVMDiskBudgetMiB = 272 * 1024;
  systemd.services."microvm@agents".unitConfig.RequiresMountsFor = [ "/mnt/agents" ];
  systemd.services."microvm@agents".requires = [ "agent-storage.service" ];
  systemd.services."microvm@ops".unitConfig.RequiresMountsFor = [ "/mnt/agents" ];
  systemd.services."microvm@ops".requires = [ "agent-storage.service" ];
  systemd.services.agent-storage = {
    requires = [ "mnt-agents.mount" ];
    after = [ "mnt-agents.mount" ];
    before = [
      "microvm@agents.service"
      "microvm@ops.service"
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/install -d -m 0750 -o microvm -g kvm /mnt/agents /mnt/agents/ops
    '';
  };
  # The runner lives on the agents partition: /mnt/agents/amp, bind-mounted at its state
  # directory /var/lib/amp-runner, which is also its home and working directory, holds its
  # state and labs, such as a Kata VM disk. It has no size limit of its own and shares the
  # partition's unreserved space with the VMs' volumes. amp reaches it only through the bind
  # mount, and /mnt/agents, where the VMs' disks are, stays closed to amp
  # (tests/agent-storage.nix). The first start copies the runner's state from the root disk,
  # which the mount then hides. The directory is mounted only once complete, and a failure
  # leaves the runner on the root disk with a warning instead of failing the switch, so a
  # deploy from this runner cannot roll back over it.
  systemd.services.amp-runner-storage = {
    wants = [ "mnt-agents.mount" ];
    after = [
      "mnt-agents.mount"
      "agent-storage.service"
    ];
    wantedBy = [ "multi-user.target" ];
    # Never remounted under a running runner.
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    script = ''
      home=/var/lib/amp-runner
      directory=/mnt/agents/amp
      if mountpoint -q "$home"; then
        exit 0
      fi
      if ! mountpoint -q /mnt/agents; then
        echo "warning: /mnt/agents is not mounted; the runner stays on the root disk" >&2
        exit 0
      fi
      if [ ! -d "$directory" ]; then
        if ! {
          rm -rf "$directory.new" &&
            install -d -m 0700 -o amp -g amp "$directory.new" &&
            { [ ! -d "$home" ] || cp -a "$home/." "$directory.new/"; } &&
            mv -T "$directory.new" "$directory"
        }; then
          rm -rf "$directory.new" || true
          echo "warning: could not copy $home to $directory; the runner stays on the root disk" >&2
          exit 0
        fi
      fi
      install -d -m 0700 -o amp -g amp "$home" &&
        mount --bind -o nodev,nosuid "$directory" "$home" ||
        echo "warning: could not mount $directory; the runner stays on the root disk" >&2
    '';
  };
  systemd.services.amp-runner = {
    wants = [ "amp-runner-storage.service" ];
    after = [ "amp-runner-storage.service" ];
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

  # services.open-webui = {
  #   enable = true;
  #   host = "0.0.0.0";
  #   openFirewall = true;
  #   environment = {
  #     OLLAMA_API_BASE_URL = "http://127.0.0.1:11434";
  #   };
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
      "owui.p.kalski.xyz" = {
        locations."/" = {
          proxyPass = "http://127.0.0.1:8080";
          proxyWebsockets = true;
        };
        forceSSL = true;
        useACMEHost = "p.kalski.xyz";
      };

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

      # Bambuddy alone, for the ops VM only, on a port its network exception names.
      "bambuddy-ops" =
        let
          endpoint = import ../modules/agents/vm/bambuddy-endpoint.nix;
          ops = import ../modules/agents/vm/ops-settings.nix;
        in
        {
          serverName = endpoint.name;
          onlySSL = true;
          useACMEHost = "p.kalski.xyz";
          listen = [
            {
              # The tap's address exists only while ops runs, so nginx could not bind it at
              # boot; the firewall opens the port on ops' tap alone, like the binary cache's.
              addr = "0.0.0.0";
              inherit (endpoint) port;
              ssl = true;
            }
          ];
          extraConfig = ''
            allow ${ops.network.guestAddress};
            deny all;
          '';
          locations."/" = {
            proxyPass = "http://127.0.0.1:${toString bambuddyPort}";
            # Print files (3MF with plates and thumbnails) often exceed nginx's 10 MiB default.
            extraConfig = "client_max_body_size 512m;";
          };
        };

      "p.kalski.xyz" = {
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
