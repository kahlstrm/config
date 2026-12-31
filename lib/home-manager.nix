{ home-manager, specialArgs }:
{
  imports = [ home-manager.home-manager ];
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = specialArgs;
  };
}
