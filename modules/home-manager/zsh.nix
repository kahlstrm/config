{ nixosConfigLocation }:
{
  config,
  lib,
  isDarwin,
  flakeRoot,
  pkgs,
  ...
}@args:
let
  dockerEnabled =
    (args.osConfig.virtualisation.docker.enable or false)
    || (
      isDarwin && lib.any (cask: (cask.name or cask) == "orbstack") (args.osConfig.homebrew.casks or [ ])
    );
  omz = "${pkgs.oh-my-zsh}/share/oh-my-zsh";
  zsh-custom = import (flakeRoot + /pkgs/zsh-custom) { inherit pkgs; };
  brewSiteFunctions =
    if pkgs.stdenv.hostPlatform.isAarch64 then
      "/opt/homebrew/share/zsh/site-functions"
    else
      "/usr/local/share/zsh/site-functions";
  omzLibs = [
    "spectrum.zsh"
    "functions.zsh"
    "clipboard.zsh"
    "completion.zsh"
    "directories.zsh"
    "key-bindings.zsh"
    "async_prompt.zsh"
    "git.zsh"
    "termsupport.zsh"
  ];
in
{
  programs.zsh = {
    enable = true;
    dotDir = "${config.xdg.configHome}/zsh";
    enableCompletion = true;
    # Use a versioned dump file keyed on fpath so /bin/zsh and Nix zsh never collide
    # and equal-count fpath swaps still refresh completions; recompile .zwc atomically.
    completionInit = ''
      autoload -Uz compinit
      _zcompdump="''${ZDOTDIR:-$HOME}/.zcompdump-''${HOST%%.*}-$ZSH_VERSION"
      _zcompdump_fpath="$_zcompdump.fpath"
      if [[ ! -r "$_zcompdump_fpath" || "$(<"$_zcompdump_fpath")" != "$fpath" ]]; then
        command rm -f "$_zcompdump" "$_zcompdump.zwc"
        compinit -i -d "$_zcompdump"
        print -r -- "$fpath" >| "$_zcompdump_fpath"
      else
        compinit -i -d "$_zcompdump"
      fi
      if [[ -f "$_zcompdump" && ( ! -f "$_zcompdump.zwc" || "$_zcompdump" -nt "$_zcompdump.zwc" ) ]]; then
        () {
          setopt localoptions nobgnice
          {
            zcompile "$1.$$.zwc" "$1" 2>/dev/null \
              && command mv -f "$1.$$.zwc" "$1.zwc" 2>/dev/null \
              || command rm -f "$1.$$.zwc"
          } &!
        } "$_zcompdump"
      fi
      unset _zcompdump _zcompdump_fpath
    '';
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    sessionVariables = {
      LANG = "en_US.UTF-8";
      LC_CTYPE = "en_US.UTF-8";
      LC_ALL = "en_US.UTF-8";
      PAGER = "less -FiRSwX";
      MANPAGER = "sh -c 'col -bx | bat -l man -p'";
      MANROFFOPT = "-c";
    };

    shellAliases = {
      ls = "ls --color=auto";
      rg = "rg --hidden --glob '!.git'";
      cat = "bat --style plain --paging=never";
      # used by git-extended oh-my-zsh plugin
      dotfiles = "git --git-dir ${nixosConfigLocation}/.git --work-tree ${nixosConfigLocation}";
      aliasrg = "alias | rg";
      pollama = "OLLAMA_HOST=https://ollama.p.kalski.xyz ollama";
      claudec = "claude --continue";
      clauder = "claude --resume";
      claudew = "claude --worktree";
      gemini = "gemini --model pro";
      geminic = "gemini resume latest";
      geminir = "gemini resume";
      oc = "opencode";
    }
    // lib.optionalAttrs dockerEnabled {
      dcup = "docker compose up";
      dcdown = "docker compose down";
    }
    // lib.optionalAttrs (args.osConfig.programs.nix-ld.enable or false) {
      nix-ld-enable = "export LD_LIBRARY_PATH=$NIX_LD_LIBRARY_PATH";
    };
  };

  programs.zsh.initContent = lib.mkMerge [
    (lib.mkBefore ''
      # Only bootstrap nix-daemon.sh when system /etc/zshenv has not already configured NIX_PROFILES;
      # sourcing it unconditionally overwrites nix-darwin's NIX_PROFILES and drops system/user completions.
      if [[ -z "''${NIX_PROFILES:-}" && -f /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]]; then
        . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
      fi
      # Never leak FPATH into child shells (which invalidates their compinit cache).
      typeset +x FPATH
    '')
    (lib.mkOrder 550 ''
      # Also prepend Homebrew site-functions here so shells skipping /etc/zshrc (e.g. NOSYSZSHRC=1)
      # keep the exact same fpath and do not invalidate .zcompdump.
      fpath=(${lib.optionalString isDarwin ''"${brewSiteFunctions}"''} $fpath ${lib.optionalString dockerEnabled ''"${zsh-custom.out}/completions"''})
      # Nix zsh already includes its own /nix/store/.../share/zsh/$ZSH_VERSION/functions in fpath;
      # drop duplicate profile copies so compaudit does not scan the same built-ins 3x.
      if (( ''${fpath[(I)/nix/store/*-zsh-*/share/zsh/$ZSH_VERSION/functions]} )); then
        fpath=(''${fpath:#*/share/zsh/$ZSH_VERSION/functions} ''${(M)fpath:#/nix/store/*-zsh-*/share/zsh/$ZSH_VERSION/functions})
      fi
    '')
    # Load cherry-picked Oh My Zsh libs/plugins/theme after compinit (570) and autosuggestions (700),
    # and before fzf (910), shellAliases (1100), and syntax-highlighting (1200).
    (lib.mkOrder 800 ''
      ZSH_CACHE_DIR="''${XDG_CACHE_HOME:-$HOME/.cache}/zsh"
      [[ -d "$ZSH_CACHE_DIR" ]] || mkdir -p "$ZSH_CACHE_DIR"
      setopt interactivecomments prompt_subst
      autoload -Uz colors && colors
      ${lib.concatMapStringsSep "\n" (f: ''source "${omz}/lib/${f}"'') omzLibs}
      source "${omz}/plugins/git/git.plugin.zsh"
      ${lib.optionalString dockerEnabled ''source "${zsh-custom.out}/plugins/docker-aliases/docker-aliases.plugin.zsh"''}
      source "${zsh-custom.out}/plugins/git-extended/git-extended.plugin.zsh"
      source "${zsh-custom.out}/themes/${zsh-custom.theme}.zsh-theme"
    '')
    # Set PATH before cloud completions (990) probe for user-installed tools.
    (lib.mkOrder 950 (
      # Static equivalent of `mise activate --shims zsh` (checked in tests/zsh-startup.nix).
      lib.optionalString isDarwin ''
        export PATH="''${MISE_DATA_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/mise}/shims:$PATH"
      ''
    ))
    (lib.mkOrder 960 ''
      # Assumes GOPATH is exported or default ~/go (avoids spawning go on startup).
      PATH="$PATH:$HOME/.local/bin:''${GOPATH:-$HOME/go}/bin"
    '')
    (
      if isDarwin then
        ''
          listport() {
             if [ ! -z "$1" ]; then
                 lsof -nP -iTCP:$1 -sTCP:LISTEN
                 return
             fi
             lsof -nP -iTCP -sTCP:LISTEN
          }
        ''
      else
        ''
          listport() {
             if [ ! -z "$1" ]; then
                 ss -tnlp | grep ":$1 "
                 return
             fi
             ss -tnlp
          }
        ''
    )
    ''
      if [ -f ~/.zshrc_external ]; then
        source ~/.zshrc_external
      fi
    ''
  ];
}
