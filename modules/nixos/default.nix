{
  pkgs,
  currentSystemUser,
  currentSystemName,
  isLinux,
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
  programs.npm.enable = true;

  networking.hostName = currentSystemName;

  users.users.${currentSystemUser} = {
    isNormalUser = true;
    home = "/home/${currentSystemUser}";
    extraGroups = [
      "docker"
      "wheel"
    ];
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
  programs.nix-ld.enable = true;
  virtualisation.docker.enable = true;
}
