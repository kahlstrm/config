{
  inputOverlays,
  inputs,
  flakeRootPath,
  personalEmail,
}:

name:
{
  system,
  user,
  email,
  gui ? true,
  desktop ? null,
  useOutOfStoreSymlink ? true,
  allowUnfree ? true,
  # https://github.com/nix-community/lanzaboote/blob/master/docs/QUICK_START.md
  secureBoot ? false,
  # Package categories - all default to true for backwards compatibility
  packages ? { },
}:

let
  overlays = inputOverlays ++ import ./overlays.nix;
  # Resolves NixOS vs nix-darwin inputs and builders.
  inherit
    (import ./resolve-inputs.nix {
      inherit
        system
        inputs
        ;
    })
    isDarwin
    isLinux
    lib
    systemFunc
    nix-index-database
    os-short
    home-manager
    lanzaboote
    nixarr
    ;
  guiEnabled = gui || isDarwin;
  desktops = {
    gnome = ../modules/gnome.nix;
    hyprland = ../modules/hyprland.nix;
  };
  devEnabled = packages.dev or true;
  # The config files for this system.
  nixConfig = ../modules/nix-config;
  machineConfig = ../machines/${name}.nix;
  OSConfig = ../modules/${os-short};
  HMConfig = ../modules/home-manager;
  shared = ../modules/shared.nix;
  systemPackages = import ../modules/packages.nix {
    packages = {
      gui = guiEnabled;
    }
    // packages;
  };
  specialArgs = {
    inherit
      devEnabled
      inputs
      guiEnabled
      isDarwin
      isLinux
      os-short
      nix-index-database
      useOutOfStoreSymlink
      personalEmail
      ;
    resolvedModules = {
      nixarr = nixarr.nixosModules.default;
      jovian = inputs.jovian.nixosModules.jovian;
      mdatp = inputs.mdatp.nixosModules.mdatp;
      nixos-hardware = inputs.nixos-hardware.nixosModules;
    };
    currentSystem = system;
    currentSystemName = name;
    currentSystemUser = user;
    currentSystemEmail = email;
    flakeRoot = flakeRootPath;
  };
in
assert lib.assertMsg (
  desktop == null || (isLinux && gui && builtins.hasAttr desktop desktops)
) "mkSystem ${name}: desktop must be null or, on Linux with gui enabled, gnome or hyprland";
systemFunc {
  inherit system specialArgs;
  # We expose some extra arguments so that our modules can parameterize
  # better based on these values.
  modules = [
    {
      # Apply our overlays. Overlays are keyed by system type so we have
      # to go through and apply our system type. We do this first so
      # the overlays are available globally.
      nixpkgs.overlays = overlays;

      # Allow unfree packages.
      nixpkgs.config.allowUnfree = allowUnfree;
    }

    nixConfig
    systemPackages
    shared
    OSConfig
    # TODO: make user config & home-manager optional
    (import ./home-manager.nix { inherit home-manager specialArgs; })
    {
      home-manager.users.${user} = import HMConfig;
    }
    machineConfig
  ]
  ++ lib.optional (desktop != null) desktops.${desktop}
  ++ (lib.optionals isLinux [
    inputs.agenix.nixosModules.default
  ])
  ++ (lib.optionals devEnabled [
    ../modules/codex.nix
  ])
  ++ (lib.optionals secureBoot [
    lanzaboote.nixosModules.lanzaboote
    ../modules/lanzaboote.nix
  ]);
}
