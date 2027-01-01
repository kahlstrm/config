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
  agentInstructions = configPath + /agents/instructions.md;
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
    ./git.nix
    ./gh.nix
    ./ssh.nix
    ./btop.nix
    ./neovim.nix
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
    ./antigravity.nix
    ./codex.nix
    ./direnv.nix
  ];
  home.stateVersion = "24.11";

  xdg.enable = true;
  # Skip generating the Home Manager options manpage (keeps package man pages intact).
  manual.manpages.enable = false;

  #---------------------------------------------------------------------
  # dotfiles
  #---------------------------------------------------------------------

  home.file = lib.mkIf devEnabled {
    ".claude/CLAUDE.md".source = agentInstructions;
    ".claude/skills".source = agentSkillsPath;
    ".agents/skills".source = agentSkillsPath;
    ".gemini/GEMINI.md".source = agentInstructions;
    ".gemini/config/skills".source = agentSkillsPath;
    ".codex/AGENTS.md".source = agentInstructions;
  };

  xdg.configFile = {
    "opencode/AGENTS.md" = lib.mkIf devEnabled { source = agentInstructions; };
  }
  // (lib.optionalAttrs guiEnabled {
    "ghostty/config".source = lib.mkDefault (configPath + /ghostty/config);
  })
  // (lib.optionalAttrs isDarwin {
    "linearmouse".source = configPath + /linearmouse;
    "mise".source = configPath + /mise;
    # linearmouse will overwrite the file when changed in config.
    # Changes should be made via Nix config.
    # https://github.com/nix-community/home-manager/issues/3090
    "linearmouse".force = true;
  })
  // (lib.optionalAttrs (guiEnabled && isLinux) {
    "ghostty/linux-keybinds".source = configPath + /ghostty/linux-keybinds;
  });

  programs.fzf.enable = true;
}
