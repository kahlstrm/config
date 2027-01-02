{
  packages ? { },
}:
let
  # Package category defaults and validation
  defaults = {
    admin = true;
    dev = true;
    cloud = true;
    databases = true;
    gui = true;
  };
  extraKeys = removeAttrs packages (builtins.attrNames defaults);
  cfg =
    assert
      extraKeys == { } || throw "unknown package categories: ${toString (builtins.attrNames extraKeys)}";
    defaults // packages;
in
{
  lib,
  pkgs,
  isDarwin,
  isLinux,
  currentSystem,
  currentSystemName,
  toolchainEnabled,
  ...
}:

let
  # Darwin Rust builds need libiconv on the linker search path.
  withLibiconv =
    compiler:
    compiler.override {
      extraBuildCommands = ''
        echo " -L${pkgs.libiconv}/lib" >> $out/nix-support/cc-ldflags
      '';
    };

  # Core packages - always installed on all systems
  corePackages = with pkgs; [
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
  ];

  # Admin packages - system administration and diagnostics
  adminPackages = with pkgs; [
    inetutils
    dig
    tcpdump
    killall
    wireguard-tools
    openssl
    dust
  ];

  adminLinuxPackages = with pkgs; [
    openssh
    parted
    lm_sensors
    btrfs-progs
    pciutils
  ];

  # Dev packages - programming languages, build tools
  devPackages =
    with pkgs;
    [
      gh
      agenix
    ]
    ++ lib.optionals toolchainEnabled [
      rustup
      go
    ]
    ++ [
      shellcheck
      nodejs_24
      pnpm
      python3
    ]
    ++ lib.optional toolchainEnabled uv
    ++ [
      gnumake
      just
      nixfmt
      tlrc
      actionlint
    ];

  devDarwinPackages = with pkgs; [
    (withLibiconv clang)
    (lib.lowPrio (withLibiconv gcc))
    dockutil
    cocoapods
    llvmPackages.bintools-unwrapped
    mise
  ];

  devLinuxPackages = with pkgs; lib.optional toolchainEnabled gcc ++ [ bubblewrap ];

  # Cloud packages - cloud SDKs and Kubernetes tools
  cloudPackages = with pkgs; [
    awscli2
    google-cloud-sdk
    ssm-session-manager-plugin
    kubectl
    tflint
    tenv
  ];

  # Database packages - database CLI clients
  databasePackages = with pkgs; [
    sqlite
  ];

  # GUI packages
  guiLinuxPackages = with pkgs; [
    brave
    bitwarden-desktop
    wl-clipboard
    ghostty
    t3code.desktop
  ];

  guiLinuxAmd64Packages = with pkgs; [
    spotify
  ];

in
{
  environment.systemPackages =
    # Core - always installed
    corePackages
    # Admin - system administration tools
    ++ lib.optionals cfg.admin adminPackages
    ++ lib.optionals (cfg.admin && isLinux) adminLinuxPackages
    # Dev - development tools
    ++ lib.optionals cfg.dev devPackages
    ++ lib.optionals (cfg.dev && isDarwin) devDarwinPackages
    ++ lib.optionals (cfg.dev && isLinux) devLinuxPackages
    # Cloud - cloud and k8s tools
    ++ lib.optionals cfg.cloud cloudPackages
    # Databases - database clients
    ++ lib.optionals cfg.databases databasePackages
    # GUI packages
    ++ lib.optionals (cfg.gui && isLinux) guiLinuxPackages
    ++ lib.optionals (cfg.gui && currentSystem == "x86_64-linux") guiLinuxAmd64Packages;

  environment.variables.EDITOR = "vim";
  home-manager.extraSpecialArgs.cloudEnabled = cfg.cloud;
  environment.variables.TENV_AUTO_INSTALL = lib.mkIf cfg.cloud "true";
}
