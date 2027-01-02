{
  pkgs,
  lib,
  isLinux,
  currentSystemName,
  ...
}:
{
  environment.variables.EDITOR = "vim";
  environment.systemPackages =
    with pkgs;
    [
      sqlite
      nixos-rebuild
      dix
      coreutils
      gnused
      vim
      git
      (if currentSystemName == "frame-work" || currentSystemName == "pannu" then btop-rocm else btop)
      wget
      bat
      jq
      yq-go
      fd
      fzf
      ripgrep
      tree
      tmux
      unzip
      zip
      file
      lsof
      gnupg
      hyperfine
      inetutils
      dig
      tcpdump
      killall
      wireguard-tools
      openssl
      dust
    ]
    ++ lib.optionals isLinux [
      openssh
      parted
      lm_sensors
      btrfs-progs
      pciutils
    ];
}
