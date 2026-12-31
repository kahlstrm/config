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
    # Hosts decrypt backup and ACME secrets with their host keys via sops-nix.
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

    nix-homebrew.url = "github:zhaofengli/nix-homebrew";

    # Secure boot, instructions https://github.com/nix-community/lanzaboote/blob/master/docs/QUICK_START.md
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    jovian = {
      url = "github:Jovian-Experiments/Jovian-NixOS";
      inputs.nixpkgs.follows = "nixpkgs-unstable-nixos";
    };

    nixarr = {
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
        inputs.agenix.overlays.default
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
          agent-sops-recipients = import ./tests/agent-sops-recipients.nix { inherit pkgs; };
          # The deployment runner's unit tests run in its Go build.
          agent-deploy-worker = pkgs.callPackage ./modules/agents/environment/deploy-runner.nix { };
          skills-readme = pkgs.callPackage ./tools/skills-readme/package.nix { };
          screensaver = pkgs.callPackage ./tools/screensaver/package.nix { };
          wallpaper-cycle = pkgs.callPackage ./tools/wallpaper-cycle/package.nix { };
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
          neovim-startup = import ./tests/neovim-startup.nix { inherit pkgs inputs; };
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
          neovim-startup = import ./tests/neovim-startup.nix { inherit pkgs inputs; };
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
      };

      nixosConfigurations.pannu = mkSystem "pannu" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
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

      nixosConfigurations.poenttoe = mkSystem "poenttoe" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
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
        secureBoot = true;
      };

      nixosConfigurations.kiuas = mkSystem "kiuas" {
        system = "x86_64-linux";
        user = "kahlstrm";
        email = personalEmail;
        secureBoot = true;
      };
    };
}
