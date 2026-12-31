{
  currentSystemName,
  devEnabled,
  guiEnabled,
  isDarwin,
  isLinux,
  nix-index-database,
  lib,
  config,
  flakeRoot,
  ...
}:

let
  nixosConfigLocation = "${config.home.homeDirectory}/config";
  configPath = flakeRoot + /config;
  agentSkillsPath = configPath + /agents/skills;
in
{
  imports = [
    nix-index-database.homeModules.nix-index
    {
      programs.nix-index-database.comma.enable = true;
      programs.nix-index.enableZshIntegration = false;
      programs.nix-index.enableBashIntegration = false;
      programs.nix-index.enableFishIntegration = false;
    }
    (import ./zsh.nix { inherit nixosConfigLocation; })
    (import ./nh.nix { inherit nixosConfigLocation; })
    ./antigravity.nix
    ./git.nix
    ./gh.nix
    ./ssh.nix
    ./btop.nix
  ]
  ++ lib.optionals isDarwin [
    (import ./spaceman.nix { inherit nixosConfigLocation; })
  ]
  ++ lib.optionals guiEnabled [ ./t3code.nix ]
  ++ lib.optionals (currentSystemName != "pannu") [
    (import ./remote-builder.nix {
      hostName = "p.kalski.xyz";
      sshKey = if isDarwin then "/var/root/.ssh/pannu-builder" else "/root/.ssh/pannu-builder";
    })
  ]
  ++ lib.optionals devEnabled [
    ./codex.nix
    ./direnv.nix
    (import ./neovim.nix { inherit nixosConfigLocation; })
  ];
  home.stateVersion = "24.11";

  xdg.enable = true;
  # Skip generating the Home Manager options manpage (keeps package man pages intact).
  manual.manpages.enable = false;

  #---------------------------------------------------------------------
  # dotfiles
  #---------------------------------------------------------------------

  home.file = {
    ".claude/CLAUDE.md".source = configPath + /agents/instructions.md;
    ".claude/skills".source = agentSkillsPath;
    ".agents/skills".source = agentSkillsPath;
    ".gemini/GEMINI.md".source = configPath + /agents/instructions.md;
    ".gemini/config/skills".source = agentSkillsPath;
    ".codex/AGENTS.md".source = configPath + /agents/instructions.md;
  }
  // (lib.optionalAttrs isDarwin { } // (lib.optionalAttrs isLinux { }));

  xdg.configFile = {
    "opencode/AGENTS.md".source = configPath + /agents/instructions.md;
    "ghostty/config".source = lib.mkDefault (configPath + /ghostty/config);
  }
  // (lib.optionalAttrs isDarwin {
    "linearmouse".source = configPath + /linearmouse;
    "mise".source = configPath + /mise;
    # linearmouse will overwrite the file when changed in config.
    # Changes should be made via Nix config.
    # https://github.com/nix-community/home-manager/issues/3090
    "linearmouse".force = true;
  })
  // (lib.optionalAttrs isLinux {
    "ghostty/linux-keybinds".source = configPath + /ghostty/linux-keybinds;
  });

  programs = {

    fzf.enable = true;

    # TODO: find out how to tmux
    # tmux = {
    #   enable = true;
    #   terminal = "xterm-256color";
    #   shortcut = "l";
    #   secureSocket = false;
    #   mouse = true;
    #
    #   extraConfig = ''
    #     set -ga terminal-overrides ",*256col*:Tc"
    #
    #     set -g @dracula-show-battery false
    #     set -g @dracula-show-network false
    #     set -g @dracula-show-weather false
    #
    #     bind -n C-k send-keys "clear"\; send-keys "Enter"
    #
    #     run-shell ${sources.tmux-pain-control}/pain_control.tmux
    #     run-shell ${sources.tmux-dracula}/dracula.tmux
    #   '';
    # };
  };

}
