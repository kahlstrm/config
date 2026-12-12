# Contracts and runtime behavior tests for zsh startup, cherry-picked OMZ modules,
# static Homebrew/mise/GOPATH setup, and completion isolation.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  darwin =
    (inputs.darwin-unstable.lib.darwinSystem {
      system = "aarch64-darwin";
      specialArgs = {
        inherit inputs;
        currentSystemUser = "test";
        currentSystemName = "test-darwin";
      };
      modules = [ ../modules/darwin ];
    }).config;

  nixos =
    (inputs.nixpkgs-unstable-nixos.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = {
        inherit inputs;
        currentSystemUser = "test";
        currentSystemName = "test-nixos";
        isLinux = true;
        guiEnabled = true;
      };
      modules = [
        ../modules/nixos
        {
          system.stateVersion = "26.05";
          fileSystems."/" = {
            device = "/dev/null";
            fsType = "ext4";
          };
        }
      ];
    }).config;

  hmInput =
    if isDarwin then inputs.home-manager-unstable-darwin else inputs.home-manager-unstable-nixos;
  nixIndexInput =
    if isDarwin then inputs.nix-index-database-darwin else inputs.nix-index-database-nixos;

  hmConfig =
    (hmInput.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit isDarwin;
        isLinux = !isDarwin;
        devEnabled = true;
        guiEnabled = true;
        currentSystemName = "test-${if isDarwin then "darwin" else "linux"}";
        currentSystemUser = "tester";
        currentSystemEmail = "test@example.com";
        personalEmail = "test@example.com";
        nix-index-database = nixIndexInput;
        useOutOfStoreSymlink = false;
        pkgs-unstable = pkgs;
        flakeRoot = ../.;
      };
      modules = [
        ../modules/home-manager
        {
          home.username = "tester";
          home.homeDirectory = if isDarwin then "/Users/tester" else "/home/tester";
          programs.zsh.history.path = "$ZDOTDIR/.zsh_history";
        }
      ];
    }).config;

  zshrcFile = pkgs.writeText "generated-zshrc" hmConfig.home.file.".config/zsh/.zshrc".text;
  darwinBrewInit = pkgs.writeText "darwin-brew-init.zsh" darwin.programs.zsh.interactiveShellInit;
  darwinEtcZshrc = darwin.environment.etc."zshrc".text;
  nixosEtcZshrc = nixos.environment.etc."zshrc".text;
in
# System-level /etc/zshrc contracts: no duplicate compinit/promptinit or brew shellenv fork.
assert darwin.programs.zsh.enableGlobalCompInit == false;
assert darwin.programs.zsh.enableBashCompletion == false;
assert darwin.programs.zsh.promptInit == "";
assert darwin.nix-homebrew.enableZshIntegration == false;
assert !(lib.hasInfix "brew shellenv" darwinEtcZshrc);
assert !(lib.hasInfix "export FPATH" darwinEtcZshrc);
assert !(lib.hasInfix "compinit" darwinEtcZshrc);
assert !(lib.hasInfix "promptinit" darwinEtcZshrc);
assert lib.hasInfix ''export HOMEBREW_PREFIX="/opt/homebrew"'' darwinEtcZshrc;
assert lib.hasInfix "/opt/homebrew/share/zsh/site-functions" darwinEtcZshrc;

assert nixos.programs.zsh.enableGlobalCompInit == false;
assert nixos.programs.zsh.promptInit == "";
assert !(lib.hasInfix "compinit" nixosEtcZshrc);
assert !(lib.hasInfix "promptinit" nixosEtcZshrc);

# Generated .zshrc contracts: no oh-my-zsh.sh, no runtime mise/go forks.
assert !(lib.hasInfix "oh-my-zsh.sh" hmConfig.home.file.".config/zsh/.zshrc".text);
assert !(lib.hasInfix "mise activate" hmConfig.home.file.".config/zsh/.zshrc".text);
assert !(lib.hasInfix "go env GOPATH" hmConfig.home.file.".config/zsh/.zshrc".text);

pkgs.runCommand "zsh-startup-tests"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.gnugrep
      pkgs.mise
      pkgs.zsh
    ];
  }
  ''
    set -euo pipefail

    # 1. Verify static mise shim PATH still matches `mise activate --shims zsh` verbatim
    # for both XDG_DATA_HOME and MISE_DATA_DIR overrides.
    # Use paths outside /nix because mise's activate_shims skips /nix/* paths.
    mkdir -p "$TMPDIR/mise-home" "$TMPDIR/mise-state" "$TMPDIR/mise-config" "$TMPDIR/mise-cache"
    mise_data="/var/empty/mise-test-data"
    mise_out=$(env -i \
      TMPDIR="$TMPDIR" \
      HOME="$TMPDIR/mise-home" \
      XDG_DATA_HOME="$mise_data" \
      XDG_STATE_HOME="$TMPDIR/mise-state" \
      XDG_CONFIG_HOME="$TMPDIR/mise-config" \
      XDG_CACHE_HOME="$TMPDIR/mise-cache" \
      PATH="${pkgs.mise}/bin:${pkgs.coreutils}/bin" \
      mise activate --shims zsh)
    expected_mise="export PATH=\"$mise_data/mise/shims:\$PATH\""
    if [ "$mise_out" != "$expected_mise" ]; then
      echo "mise activate --shims zsh output drifted for XDG_DATA_HOME!" >&2
      echo "  expected: $expected_mise" >&2
      echo "  actual:   $mise_out" >&2
      exit 1
    fi

    mise_override="/var/empty/mise-custom-dir"
    mise_override_out=$(env -i \
      TMPDIR="$TMPDIR" \
      HOME="$TMPDIR/mise-home" \
      XDG_DATA_HOME="$mise_data" \
      MISE_DATA_DIR="$mise_override" \
      XDG_STATE_HOME="$TMPDIR/mise-state" \
      XDG_CONFIG_HOME="$TMPDIR/mise-config" \
      XDG_CACHE_HOME="$TMPDIR/mise-cache" \
      PATH="${pkgs.mise}/bin:${pkgs.coreutils}/bin" \
      mise activate --shims zsh)
    expected_mise_override="export PATH=\"$mise_override/shims:\$PATH\""
    if [ "$mise_override_out" != "$expected_mise_override" ]; then
      echo "mise activate --shims zsh output drifted for MISE_DATA_DIR!" >&2
      echo "  expected: $expected_mise_override" >&2
      echo "  actual:   $mise_override_out" >&2
      exit 1
    fi

    # 2. Syntax-check the generated .zshrc and Darwin brew snippet.
    zsh -n ${zshrcFile}
    zsh -n ${darwinBrewInit}

    # 3. Boot an interactive zsh with the real generated .zshrc in an isolated HOME/ZDOTDIR.
    mkdir -p "$TMPDIR/home" "$TMPDIR/zdot" "$TMPDIR/data" "$TMPDIR/cache" "$TMPDIR/repo"
    cp ${zshrcFile} "$TMPDIR/zdot/.zshrc"

    # Create a real temp git repo for testing git_prompt_info and PS1 expansion.
    git -C "$TMPDIR/repo" init -q -b main
    git -C "$TMPDIR/repo" config user.email "test@example.com"
    git -C "$TMPDIR/repo" config user.name "Tester"
    touch "$TMPDIR/repo/file.txt"
    git -C "$TMPDIR/repo" add file.txt
    git -C "$TMPDIR/repo" commit -q -m "init"

    # Build a fake profile exposing duplicate share/zsh/$ZSH_VERSION/functions to test fpath dedup.
    zsh_ver=$(zsh -c 'print -r -- $ZSH_VERSION')
    mkdir -p "$TMPDIR/fake-profile/share/zsh/$zsh_ver/functions"
    chmod -R go-w "$TMPDIR/fake-profile" "$TMPDIR/zdot" "$TMPDIR/home"

    # The Darwin Nix build sandbox blocks opening /etc/group, which compaudit's fallback getent greps.
    sandbox_bin=""
    if ! cat /etc/group >/dev/null 2>&1; then
      mkdir -p "$TMPDIR/sandbox-bin"
      printf '#!/bin/sh\nexit 1\n' > "$TMPDIR/sandbox-bin/getent"
      chmod +x "$TMPDIR/sandbox-bin/getent"
      sandbox_bin="$TMPDIR/sandbox-bin:"
    fi

    # Run interactive zsh sourcing .zshrc with an intentionally leaked FPATH in the parent env.
    # Capture stderr separately so any broken OMZ lib/plugin/theme fails the test.
    env -i \
      TMPDIR="$TMPDIR" \
      HOME="$TMPDIR/home" \
      USER="tester" \
      LOGNAME="tester" \
      LANG="C.UTF-8" \
      TERM="xterm-256color" \
      ZDOTDIR="$TMPDIR/zdot" \
      XDG_DATA_HOME="$TMPDIR/data" \
      XDG_CACHE_HOME="$TMPDIR/cache" \
      NIX_PROFILES="$TMPDIR/fake-profile" \
      FPATH="/tmp/leaked-fpath:${pkgs.zsh}/share/zsh/$zsh_ver/functions" \
      PATH="''${sandbox_bin}${pkgs.git}/bin:${pkgs.gnugrep}/bin:${pkgs.coreutils}/bin:${pkgs.zsh}/bin" \
      zsh -f -i -c '
        setopt zle
        ${lib.optionalString isDarwin "source ${darwinBrewInit}"}
        source "$ZDOTDIR/.zshrc" 2>"$TMPDIR/zshrc.stderr"
        set -e
        if [[ -s "$TMPDIR/zshrc.stderr" ]]; then
          echo "Unexpected stderr while sourcing .zshrc:" >&2
          cat "$TMPDIR/zshrc.stderr" >&2
          exit 1
        fi

        # FPATH must not remain exported to child processes, and NIX_PROFILES must not be clobbered.
        if [[ ''${(t)FPATH} == *export* ]]; then
          echo "FPATH is still exported!" >&2
          exit 1
        fi
        [[ "$NIX_PROFILES" == "$TMPDIR/fake-profile" ]] || { echo "NIX_PROFILES was clobbered: $NIX_PROFILES" >&2; exit 1; }

        # fpath deduplication: only one share/zsh/$ZSH_VERSION/functions directory remains.
        typeset -a fn_dirs
        fn_dirs=(''${(M)fpath:#*/share/zsh/$ZSH_VERSION/functions})
        if (( ''${#fn_dirs} != 1 )); then
          echo "Expected 1 zsh functions dir in fpath, got ''${#fn_dirs}: ''${fn_dirs[*]}" >&2
          exit 1
        fi

        # Versioned zcompdump file was created.
        dump="$ZDOTDIR/.zcompdump-''${HOST%%.*}-$ZSH_VERSION"
        [[ -f "$dump" ]] || { echo "Missing versioned zcompdump: $dump" >&2; exit 1; }

        # Keybindings from OMZ key-bindings.zsh AND fzf (order 800 vs 910) both survived.
        [[ "$(bindkey "^[[A")" == *up-line-or-beginning-search* ]] || { echo "Missing Up prefix search binding" >&2; exit 1; }
        [[ "$(bindkey "^[[B")" == *down-line-or-beginning-search* ]] || { echo "Missing Down prefix search binding" >&2; exit 1; }
        [[ "$(bindkey "^R")" == *fzf-history-widget* ]] || { echo "fzf ^R binding was clobbered" >&2; exit 1; }

        # Completion menu, interactivecomments, and directory options from OMZ libs.
        [[ "$options[interactivecomments]" == on ]] || { echo "interactivecomments not enabled" >&2; exit 1; }
        [[ "$options[autocd]" == on ]] || { echo "auto_cd not enabled" >&2; exit 1; }
        [[ "$options[autopushd]" == on ]] || { echo "auto_pushd not enabled" >&2; exit 1; }
        [[ "$(zstyle -L ":completion:*" menu)" == *"menu select"* ]] || { echo "completion menu select missing" >&2; exit 1; }
        [[ "''${_comps[terraform]:-}" == "_terraform" ]] || { echo "terraform completion missing" >&2; exit 1; }
        [[ "''${_comps[docker]:-}" == "_docker" ]] || { echo "docker completion missing" >&2; exit 1; }
        autoload -Uz +X _docker
        [[ "''${functions[_docker]}" == *__complete* ]] || { echo "docker completion fell back to legacy script without __complete" >&2; exit 1; }

        # Expected aliases from cherry-picked OMZ plugins, zsh-custom, and shellAliases.
        for a in gst gl gcm tfa tfp dps cgrt k l - ls; do
          (( $+aliases[$a] )) || { echo "Missing expected alias: $a" >&2; exit 1; }
        done
        [[ "''${aliases[ls]}" == "ls --color=auto" ]] || { echo "shellAliases ls was overwritten: ''${aliases[ls]}" >&2; exit 1; }
        [[ "''${aliases[k]}" == "kubectl" ]] || { echo "k alias wrong: ''${aliases[k]}" >&2; exit 1; }

        # Async git prompt engine and af-magic-customized PS1 expansion in a real git repo.
        (( $+functions[git_prompt_info] )) || { echo "git_prompt_info missing" >&2; exit 1; }
        (( ''${precmd_functions[(I)_omz_async_request]} )) || { echo "_omz_async_request not registered in precmd_functions" >&2; exit 1; }
        cd "$TMPDIR/repo"
        git_info=$(_omz_git_prompt_info)
        [[ "$git_info" == *main* ]] || { echo "Expected branch main in _omz_git_prompt_info, got: $git_info" >&2; exit 1; }
        COLUMNS=120
        expanded_ps1="''${(e)PS1}" 2>"$TMPDIR/ps1.stderr"
        if [[ -s "$TMPDIR/ps1.stderr" ]]; then
          echo "PS1 expansion emitted stderr:" >&2
          cat "$TMPDIR/ps1.stderr" >&2
          exit 1
        fi
        [[ -n "$expanded_ps1" ]] || { echo "Expanded PS1 is empty" >&2; exit 1; }

        # Clipboard helper required by git plugin (e.g. gbcopy).
        (( $+functions[clipcopy] )) || { echo "clipcopy missing (needed by git plugin)" >&2; exit 1; }

        # Terminal support precmd hooks (including omz_termsupport_cwd -> omz_urlencode) run cleanly.
        (( $+functions[omz_termsupport_cwd] )) || { echo "omz_termsupport_cwd missing" >&2; exit 1; }
        if ! osc7_out=$(omz_termsupport_cwd 2>"$TMPDIR/termsupport.stderr"); then
          echo "omz_termsupport_cwd failed:" >&2
          cat "$TMPDIR/termsupport.stderr" >&2
          exit 1
        fi
        if [[ -s "$TMPDIR/termsupport.stderr" ]]; then
          echo "omz_termsupport_cwd emitted stderr:" >&2
          cat "$TMPDIR/termsupport.stderr" >&2
          exit 1
        fi
        [[ "$osc7_out" == *"file://"* ]] || { echo "omz_termsupport_cwd did not emit OSC 7 file:// URI" >&2; exit 1; }
        if ! omz_termsupport_precmd >/dev/null 2>"$TMPDIR/termsupport_precmd.stderr"; then
          echo "omz_termsupport_precmd failed:" >&2
          cat "$TMPDIR/termsupport_precmd.stderr" >&2
          exit 1
        fi
        if [[ -s "$TMPDIR/termsupport_precmd.stderr" ]]; then
          echo "omz_termsupport_precmd emitted stderr:" >&2
          cat "$TMPDIR/termsupport_precmd.stderr" >&2
          exit 1
        fi

        # PATH checks: local bin, GOPATH/bin, plus Darwin mise shims and Homebrew.
        [[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || { echo "Missing ~/.local/bin in PATH" >&2; exit 1; }
        [[ ":$PATH:" == *":$HOME/go/bin:"* ]] || { echo "Missing ~/go/bin in PATH" >&2; exit 1; }
        ${lib.optionalString isDarwin ''
          [[ ":$PATH:" == *":$XDG_DATA_HOME/mise/shims:"* ]] || { echo "Missing mise shims in PATH" >&2; exit 1; }
          [[ ":$PATH:" == *":/opt/homebrew/bin:"* ]] || { echo "Missing /opt/homebrew/bin in PATH" >&2; exit 1; }
          [[ "$HOMEBREW_PREFIX" == "/opt/homebrew" ]] || { echo "HOMEBREW_PREFIX not set" >&2; exit 1; }
        ''}
      '

    # 4. Warm nested shell reuses the versioned zcompdump without rewriting it,
    # and MISE_DATA_DIR override takes precedence over XDG_DATA_HOME on Darwin.
    env -i \
      TMPDIR="$TMPDIR" \
      HOME="$TMPDIR/home" \
      USER="tester" \
      LOGNAME="tester" \
      LANG="C.UTF-8" \
      TERM="xterm-256color" \
      ZDOTDIR="$TMPDIR/zdot" \
      XDG_DATA_HOME="$TMPDIR/data" \
      MISE_DATA_DIR="$TMPDIR/custom-mise" \
      XDG_CACHE_HOME="$TMPDIR/cache" \
      NIX_PROFILES="$TMPDIR/fake-profile" \
      PATH="''${sandbox_bin}${pkgs.git}/bin:${pkgs.gnugrep}/bin:${pkgs.coreutils}/bin:${pkgs.zsh}/bin" \
      zsh -f -i -c '
        ${lib.optionalString isDarwin "source ${darwinBrewInit}"}
        source "$ZDOTDIR/.zshrc"
        set -e
        ${lib.optionalString isDarwin ''
          [[ ":$PATH:" == *":$TMPDIR/custom-mise/shims:"* ]] || { echo "MISE_DATA_DIR override ignored in PATH: $PATH" >&2; exit 1; }
        ''}
        dump="$ZDOTDIR/.zcompdump-''${HOST%%.*}-$ZSH_VERSION"
        before_inode=$(stat -c "%i" "$dump" 2>/dev/null || stat -f "%i" "$dump")
        # Spawn a nested interactive shell inheriting parent env and verify it reuses the same dump file.
        zsh -f -i -c "${lib.optionalString isDarwin "source ${darwinBrewInit}; "}source \"\$ZDOTDIR/.zshrc\""
        after_inode=$(stat -c "%i" "$dump" 2>/dev/null || stat -f "%i" "$dump")
        [[ "$before_inode" == "$after_inode" ]] || { echo "Nested shell rewrote zcompdump (inode $before_inode -> $after_inode)" >&2; exit 1; }
        ${lib.optionalString isDarwin ''
          # A shell that skips /etc/zshrc (e.g. NOSYSZSHRC=1) must keep identical fpath and reuse zcompdump.
          zsh -f -i -c "source \"\$ZDOTDIR/.zshrc\""
          nosys_inode=$(stat -c "%i" "$dump" 2>/dev/null || stat -f "%i" "$dump")
          [[ "$before_inode" == "$nosys_inode" ]] || { echo "NOSYSZSHRC shell rewrote zcompdump (inode $before_inode -> $nosys_inode)" >&2; exit 1; }
        ''}
      '

    # 5. Equal-count fpath swap invalidates zcompdump and registers the replacement completion.
    mkdir -p "$TMPDIR/profile-a/share/zsh/site-functions" "$TMPDIR/profile-b/share/zsh/site-functions"
    printf '#compdef testcmd_alpha\n_testcmd_alpha() { :; }\n' > "$TMPDIR/profile-a/share/zsh/site-functions/_testcmd_alpha"
    printf '#compdef testcmd_beta\n_testcmd_beta() { :; }\n' > "$TMPDIR/profile-b/share/zsh/site-functions/_testcmd_beta"
    chmod -R go-w "$TMPDIR/profile-a" "$TMPDIR/profile-b"
    env -i \
      TMPDIR="$TMPDIR" HOME="$TMPDIR/home" USER="tester" LOGNAME="tester" TERM="xterm-256color" \
      ZDOTDIR="$TMPDIR/zdot" XDG_DATA_HOME="$TMPDIR/data" XDG_CACHE_HOME="$TMPDIR/cache" \
      NIX_PROFILES="$TMPDIR/profile-a" \
      PATH="''${sandbox_bin}${pkgs.git}/bin:${pkgs.gnugrep}/bin:${pkgs.coreutils}/bin:${pkgs.zsh}/bin" \
      zsh -f -i -c '
        source "$ZDOTDIR/.zshrc"
        [[ "''${_comps[testcmd_alpha]:-}" == "_testcmd_alpha" ]] || { echo "profile-a completion missing" >&2; exit 1; }
      '
    env -i \
      TMPDIR="$TMPDIR" HOME="$TMPDIR/home" USER="tester" LOGNAME="tester" TERM="xterm-256color" \
      ZDOTDIR="$TMPDIR/zdot" XDG_DATA_HOME="$TMPDIR/data" XDG_CACHE_HOME="$TMPDIR/cache" \
      NIX_PROFILES="$TMPDIR/profile-b" \
      PATH="''${sandbox_bin}${pkgs.git}/bin:${pkgs.gnugrep}/bin:${pkgs.coreutils}/bin:${pkgs.zsh}/bin" \
      zsh -f -i -c '
        source "$ZDOTDIR/.zshrc"
        [[ "''${_comps[testcmd_beta]:-}" == "_testcmd_beta" ]] || { echo "equal-count fpath swap failed to load profile-b completion" >&2; exit 1; }
        [[ -z "''${_comps[testcmd_alpha]:-}" ]] || { echo "stale profile-a completion lingered after fpath swap" >&2; exit 1; }
      '

    touch "$out"
  ''
