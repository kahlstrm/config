{
  description = "Nix/NixOS system configurations";

  inputs = {
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };
    # ops decrypts its secrets with its own host key; see modules/agent-ops/default.nix.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };
    # The private secrets repository, encrypted to its consumers and the recovery key; see
    # docs/design/secrets.md.
    secrets = {
      url = "git+ssh://git@github.com/kahlstrm/secrets";
      flake = false;
    };

    nixpkgs-unstable-darwin.url = "github:nixos/nixpkgs/nixpkgs-unstable";
    nixpkgs-unstable-nixos.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-stable-nixos.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-stable-darwin.url = "github:nixos/nixpkgs/nixpkgs-26.11";
    nixpkgs-bambuddy.url = "github:NixOS/nixpkgs/b6ec51384c7827a48d6d5570f008201c25d603f4";
    bambuddy-src = {
      url = "github:kahlstrm/bambuddy/feature/process-overrides";
      flake = false;
    };

    nixpkgs-jdk24.url = "github:nixos/nixpkgs/0d05e707532d25996bd90d98a5eb467d1da9388f";

    mdatp = {
      url = "github:NitorCreations/nix-mdatp";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    home-manager-unstable-darwin = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-unstable-darwin";
    };

    home-manager-unstable-nixos = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    home-manager-stable-nixos = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-stable-nixos";
    };

    home-manager-stable-darwin = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-stable-darwin";
    };

    nix-index-database-darwin = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs-unstable-darwin";
    };

    nix-index-database-nixos = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    darwin-unstable = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs-unstable-darwin";
    };

    darwin-stable = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.11";
      inputs.nixpkgs.follows = "nixpkgs-stable-darwin";
    };

    nix-homebrew.url = "github:zhaofengli/nix-homebrew";

    # Secure boot, instructions https://github.com/nix-community/lanzaboote/blob/master/docs/QUICK_START.md
    lanzaboote-unstable = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    lanzaboote-stable = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs-stable-nixos";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    # Build a custom WSL installer
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };
    jovian = {
      url = "github:Jovian-Experiments/Jovian-NixOS";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    nixarr-stable = {
      url = "github:rasmus-kirk/nixarr";
      inputs.nixpkgs.follows = "nixpkgs-stable-nixos";
    };

    nixarr-unstable = {
      url = "github:rasmus-kirk/nixarr";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

  };

  outputs =
    {
      ...
    }@inputs:
    let
      # Overlays is the list of overlays we want to apply from flake inputs.
      inputOverlays = [
        (final: _: {
          bambuddy =
            inputs.nixpkgs-bambuddy.legacyPackages.${final.stdenv.hostPlatform.system}.bambuddy.overrideAttrs
              {
                version = "1.2.5.1";
                src = inputs.bambuddy-src;
              };
        })
      ];
      formatterNixpkgs = {
        aarch64-darwin = inputs.nixpkgs-unstable-darwin;
        aarch64-linux = inputs.nixpkgs-unstable-nixos;
        x86_64-linux = inputs.nixpkgs-unstable-nixos;
      };
      personalEmail = "kalle.ahlstrom@iki.fi";
      workEmail = "kalle.ahlstrom@nitor.com";

      mkSystem = import ./lib/mksystem.nix {
        inherit
          inputOverlays
          inputs
          ;
        flakeRootPath = ./.;
        personalEmail = personalEmail;
      };
    in
    {
      formatter = builtins.mapAttrs (
        system: nixpkgs: nixpkgs.legacyPackages.${system}.nixfmt-tree
      ) formatterNixpkgs;

      # The klusse runner's image, from the same nixpkgs as the NixOS hosts so it runs their
      # amp-cli.
      packages.x86_64-linux.amp-runner-image =
        let
          pkgs = import inputs.nixpkgs-unstable-nixos {
            system = "x86_64-linux";
            config.allowUnfreePredicate =
              package: inputs.nixpkgs-unstable-nixos.lib.getName package == "amp-cli";
          };
        in
        pkgs.callPackage ./pkgs/amp-runner-image.nix { };

      # The standalone compute runner disk image.
      packages.x86_64-linux.klusse-w1-vm =
        inputs.self.nixosConfigurations.klusse-w1.config.system.build.containerDisk;

      checks.x86_64-linux =
        let
          pkgs = inputs.nixpkgs-unstable-nixos.legacyPackages.x86_64-linux;
        in
        {
          agent-credentials = pkgs.callPackage ./modules/agent-github/package.nix { };
          agent-kubernetes-rbac = import ./tests/agent-kubernetes-rbac.nix { inherit pkgs; };
          agent-network = import ./tests/agent-network.nix { inherit pkgs; };
          agent-guest = import ./tests/agent-guest.nix { inherit pkgs inputs; };
          agent-storage = import ./tests/agent-storage.nix { inherit pkgs inputs; };
          agent-deploy = (import ./tests/agent-deploy.nix { inherit pkgs; }).host;
          agent-deploy-native = (import ./tests/agent-deploy.nix { inherit pkgs; }).native;
          agent-store-repair = import ./tests/agent-store-repair.nix { inherit pkgs; };
          agent-platforms = import ./tests/agent-platforms.nix { inherit pkgs inputs; };
          t3-host = import ./tests/t3-host.nix { inherit pkgs inputs; };
          t3-link-cap = import ./tests/t3-link-cap.nix { inherit pkgs inputs; };
          agent-ops = import ./tests/agent-ops.nix { inherit pkgs inputs; };
          agent-ops-providers = import ./tests/agent-ops-providers.nix { inherit pkgs inputs; };
          agent-ops-credentials = import ./tests/agent-ops-credentials.nix { inherit pkgs; };
          agent-ops-deploy = import ./tests/agent-ops-deploy.nix { inherit pkgs; };
          agent-amp-runner = import ./tests/agent-amp-runner.nix { inherit pkgs; };
          klusse-runner = import ./tests/klusse-runner.nix { inherit pkgs; };
          agent-sops-recipients = import ./tests/agent-sops-recipients.nix { inherit pkgs; };
          alert-intake = pkgs.runCommand "alert-intake-tests" { nativeBuildInputs = [ pkgs.bun ]; } ''
            cp ${./tools/alert-intake}/*.ts .
            HOME=$TMPDIR bun test
            touch "$out"
          '';
          # The deployment runner's unit tests run in its Go build.
          agent-deploy-worker = pkgs.callPackage ./modules/agents/environment/deploy-runner.nix { };
          agent-cache = import ./tests/agent-cache.nix { inherit pkgs; };
          agent-cache-warm =
            pkgs.runCommand "agent-cache-warm-tests" { nativeBuildInputs = [ pkgs.python3 ]; }
              ''
                mkdir -p tests modules/agents/vm
                cp ${./tests/agent-cache-warm.py} tests/agent-cache-warm.py
                cp ${./modules/agents/vm/cache-warm.py} modules/agents/vm/cache-warm.py
                python3 tests/agent-cache-warm.py
                touch "$out"
              '';
          steam-session = import ./tests/steam-session.nix { inherit pkgs; };
          system-configs = import ./tests/system-configs.nix { inherit pkgs inputs; };
          nixarr-sso = import ./tests/nixarr-sso.nix { inherit pkgs; };
          home-assistant = import ./tests/home-assistant.nix {
            pkgs = import inputs.nixpkgs-stable-nixos {
              system = "x86_64-linux";
              config.allowUnfreePredicate =
                package:
                builtins.elem (inputs.nixpkgs-stable-nixos.lib.getName package) [
                  "unifi-controller"
                  "mongodb"
                ];
            };
          };
          radxa-sata-oled = pkgs.callPackage ./modules/radxa-sata-oled/package.nix { };
          backup = import ./tests/backup.nix { inherit pkgs; };
          vpn-layer1-relay = import ./tests/vpn-layer1-relay.nix { inherit pkgs; };
          vpn-layer2-netbird = import ./tests/vpn-layer2-netbird.nix { inherit pkgs; };
          btrfs-ready-retrigger = import ./tests/btrfs-ready-retrigger.nix { inherit pkgs; };
          agent-store = import ./tests/agent-store.nix { inherit pkgs; };
          antigravity-settings = import ./tests/antigravity-settings.nix { inherit pkgs inputs; };
          zsh-startup = import ./tests/zsh-startup.nix { inherit pkgs inputs; };
          agent-microvm = import ./tests/agent-microvm.nix { inherit pkgs inputs; };
          agent-store-seed =
            pkgs.runCommand "agent-store-seed-tests"
              {
                nativeBuildInputs = [
                  pkgs.bash
                  pkgs.coreutils
                ];
              }
              ''
                bash ${./tests/agent-store-seed.sh} ${./modules/agents/vm/store-seed.sh}
                touch "$out"
              '';
        };

      checks.aarch64-darwin =
        let
          pkgs = inputs.nixpkgs-unstable-darwin.legacyPackages.aarch64-darwin;
        in
        {
          antigravity-settings = import ./tests/antigravity-settings.nix { inherit pkgs inputs; };
          zsh-startup = import ./tests/zsh-startup.nix { inherit pkgs inputs; };
        };

      darwinConfigurations.mac-personal = mkSystem "mac-personal" {
        system = "aarch64-darwin";
        user = "kalski";
        email = personalEmail;
      };

      darwinConfigurations.mac-work = mkSystem "mac-work" {
        system = "aarch64-darwin";
        user = "kahlstrm";
        email = workEmail;
        stable = false;
      };

      nixosConfigurations.pannu = mkSystem "pannu" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
        stable = false;
        gui = false;
        useOutOfStoreSymlink = false;
      };

      darwinConfigurations.agent-macos-example = inputs.darwin-unstable.lib.darwinSystem {
        specialArgs = { inherit inputs; };
        modules = [ ./tests/agent-macos-example.nix ];
      };

      nixosConfigurations.agents = inputs.nixpkgs-unstable-nixos.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [ ./machines/agents.nix ];
      };

      nixosConfigurations.klusse-w1 = inputs.nixpkgs-unstable-nixos.lib.nixosSystem {
        modules = [ ./machines/klusse-w1.nix ];
      };

      nixosConfigurations.ops = inputs.nixpkgs-unstable-nixos.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [ ./machines/ops.nix ];
      };

      nixosConfigurations.poenttoe = mkSystem "poenttoe" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
        stable = true;
        gui = false;
        useOutOfStoreSymlink = false;
        packages = {
          dev = false;
          cloud = false;
          databases = false;
        };
      };

      nixosConfigurations.zima = mkSystem "zima" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
        stable = true;
        gui = false;
        useOutOfStoreSymlink = false;
        packages = {
          dev = false;
          cloud = false;
          databases = false;
        };
      };

      nixosConfigurations.ha = mkSystem "ha" {
        system = "aarch64-linux";
        user = "kahlstrm";
        email = personalEmail;
        stable = true;
        gui = false;
        useOutOfStoreSymlink = false;
        packages = {
          dev = false;
          cloud = false;
          databases = false;
        };
      };

      nixosConfigurations.frame-work = mkSystem "frame-work" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = workEmail;
        stable = false;
        secureBoot = true;
      };

      nixosConfigurations.vm-amd = mkSystem "vm-amd" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = workEmail;
        stable = false;
        useOutOfStoreSymlink = false;
      };

      nixosConfigurations.vm-utm-aarch64 = mkSystem "vm-utm-aarch64" {
        system = "aarch64-linux";
        user = "kahlstrm";
        email = workEmail;
        stable = false;
        useOutOfStoreSymlink = false;
      };

      nixosConfigurations.vm-utm-x86_64 = mkSystem "vm-utm-x86_64" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = workEmail;
        stable = false;
        useOutOfStoreSymlink = false;
      };

      nixosConfigurations.wsl = mkSystem "wsl" {
        system = "x86_64-linux";
        user = "kahlstrm";
        # TODO: should wsl-builds have parameterized email?
        email = personalEmail;
        wsl = true;
        useOutOfStoreSymlink = false;
      };

    };
}
