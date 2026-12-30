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
  useOutOfStoreSymlink ? true,
  wsl ? false,
  stable ? false,
  allowUnfree ? true,
  # https://github.com/nix-community/lanzaboote/blob/master/docs/QUICK_START.md
  secureBoot ? false,
  # Package categories - all default to true for backwards compatibility
  packages ? { },
}:

let
  overlays = inputOverlays ++ import ./overlays.nix;
  # resolves NixOS vs nix-darwin and stable vs unstable functions
  inherit
    (import ./resolve-inputs.nix {
      inherit
        system
        stable
        inputs
        ;
    })
    isDarwin
    isLinux
    lib
    systemFunc
    nixpkgs-stable
    nixpkgs-unstable
    nix-index-database
    os-short
    home-manager
    lanzaboote
    nixarr
    ;
  guiEnabled = (!wsl && gui) || isDarwin;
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
    isStable = stable;
  };
in
assert wsl -> !isDarwin;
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
    (
      { pkgs, ... }:
      let
        pkgs-stable =
          if stable then
            pkgs
          else
            import nixpkgs-stable {
              inherit system overlays;
              config.allowUnfree = allowUnfree;
            };
        pkgs-unstable =
          if stable then
            import nixpkgs-unstable {
              inherit system overlays;
              config.allowUnfree = allowUnfree;
            }
          else
            pkgs;
      in
      {
        _module.args = {
          inherit pkgs-stable pkgs-unstable;
        };
        home-manager.extraSpecialArgs = specialArgs // {
          inherit pkgs-stable pkgs-unstable;
        };
      }
    )

    nixConfig
    systemPackages
    shared
    OSConfig
    # TODO: make user config & home-manager optional
    home-manager.home-manager
    {
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.users.${user} = import HMConfig;
    }
    machineConfig
  ]
  ++ (lib.optionals isLinux [
    inputs.agenix.nixosModules.default
  ])
  ++ (lib.optionals devEnabled [
    ../modules/codex.nix
  ])
  # Bring in WSL if this is a WSL build
  ++ (lib.optionals wsl [
    inputs.nixos-wsl.nixosModules.wsl
  ])
  ++ (lib.optionals secureBoot [
    lanzaboote.nixosModules.lanzaboote
    ../modules/lanzaboote.nix
  ]);
}
