{
  flakeRoot,
  lib,
  pkgs,
  ...
}:
let
  configPath = flakeRoot + /config;
  agentInstructions = configPath + /agents/instructions.md;
  agentSkillsPath = configPath + /agents/skills;
  difft-wrapper = pkgs.writeShellScript "difft-wrapper" ''
    if [ -n "$GIT_PAGER_IN_USE" ]; then
      exec ${lib.getExe pkgs.difftastic} "$@"
    else
      diff -u --label "a/$1" --label "b/$1" "$2" "$5"
      exit 0
    fi
  '';
in
{
  imports = [
    ./antigravity.nix
    ./codex.nix
    ./gh.nix
    ./direnv.nix
  ];
  programs.git.lfs.enable = true;
  programs.difftastic.enable = true;
  programs.git.settings.diff.external = toString difft-wrapper;
  programs.mergiraf = {
    enable = true;
    enableGitIntegration = true;
  };
  home.file = {
    ".claude/CLAUDE.md".source = agentInstructions;
    ".claude/skills".source = agentSkillsPath;
    ".agents/skills".source = agentSkillsPath;
    ".gemini/GEMINI.md".source = agentInstructions;
    ".gemini/config/skills".source = agentSkillsPath;
    ".codex/AGENTS.md".source = agentInstructions;
  };
  xdg.configFile."opencode/AGENTS.md".source = agentInstructions;
}
