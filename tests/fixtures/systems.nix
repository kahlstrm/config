{ inputs }:
{
  darwin =
    (inputs.darwin-unstable.lib.darwinSystem {
      system = "aarch64-darwin";
      specialArgs = {
        inherit inputs;
        currentSystemUser = "test";
        currentSystemName = "test-darwin";
      };
      modules = [ ../../modules/darwin ];
    }).config;
  nixos =
    (inputs.nixpkgs-unstable-nixos.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {
        inherit inputs;
        currentSystemUser = "test";
        currentSystemName = "test-nixos";
        isLinux = true;
        devEnabled = true;
        guiEnabled = true;
      };
      modules = [
        ../../modules/nixos
        {
          system.stateVersion = "26.05";
          fileSystems."/" = {
            device = "/dev/null";
            fsType = "ext4";
          };
        }
      ];
    }).config;
}
