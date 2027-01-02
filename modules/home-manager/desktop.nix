{
  lib,
  isLinux,
  flakeRoot,
  ...
}:
{
  imports = [ ./t3code.nix ];
  programs.zsh.shellAliases = lib.optionalAttrs isLinux {
    pbcopy = "wl-copy";
    pbpaste = "wl-paste";
  };
  xdg.configFile."ghostty/config".source = lib.mkDefault (flakeRoot + /config/ghostty/config);
  xdg.configFile."ghostty/linux-keybinds" = lib.mkIf isLinux {
    source = flakeRoot + /config/ghostty/linux-keybinds;
  };
}
