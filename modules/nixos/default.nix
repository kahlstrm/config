{
  config,
  lib,
  pkgs,
  currentSystemUser,
  currentSystemName,
  isLinux,
  devEnabled,
  guiEnabled,
  ...
}:

{
  imports = [
    ./base.nix
    (import ../../lib/t3-policy.nix).nixos
  ];

  # Add ~/.local/bin to PATH
  environment.localBinInPath = true;
  programs.firefox.enable = isLinux && guiEnabled;
  programs.npm.enable = lib.mkDefault devEnabled;

  networking.hostName = currentSystemName;

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    home = "/home/${currentSystemUser}";
    extraGroups = lib.optional config.virtualisation.docker.enable "docker" ++ [ "wheel" ];
    openssh.authorizedKeys.keys = (import ../../lib/ssh-keys.nix).administrators;
    shell = pkgs.zsh;
  };
  environment.shells = with pkgs; [
    bashInteractive
    zsh
  ];

  programs.zsh = {
    enable = true;
    # Home Manager owns completion and prompt setup; skip duplicate /etc/zshrc work.
    enableGlobalCompInit = false;
    promptInit = "";
  };
}
