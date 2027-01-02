# Contracts for the generic Darwin and NixOS system modules.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
  inherit (import ./fixtures/systems.nix { inherit inputs; }) darwin nixos;
  t3code = pkgs.callPackage ../pkgs/t3code.nix { };
  t3Server = pkgs.callPackage ../pkgs/t3code-server {
    t3code-unwrapped = t3code.unwrapped;
    resourceMonitor = t3code.resourceMonitor;
  };
  # The T3 desktop package a Linux GUI machine installs.
  t3Desktop =
    lib.findFirst (p: lib.hasPrefix "t3code" (p.name or "")) (throw "frame-work installs no T3 package")
      inputs.self.nixosConfigurations.frame-work.config.environment.systemPackages;
  # Exercise server roles without requiring private inputs on public CI runners.
  serverSystems = (import ../flake.nix).outputs (inputs // { secrets = toString ./fixtures; });
  server = name: serverSystems.nixosConfigurations.${name}.config;
  pannu = server "pannu";
  dockerEnabled =
    cfg:
    cfg.virtualisation.docker.enable && builtins.elem "docker" cfg.users.users.kahlstrm.extraGroups;
  dockerDisabled =
    cfg:
    !cfg.virtualisation.docker.enable && !(builtins.elem "docker" cfg.users.users.kahlstrm.extraGroups);
  kiuasSystem = inputs.self.nixosConfigurations.kiuas;
  kiuas = kiuasSystem.config;
  idle = kiuas.home-manager.users.kahlstrm.programs.noctalia.settings.idle;
  idleActions = map (name: idle.behavior.${name}) idle.behavior_order;

  macPersonalSystem = inputs.self.darwinConfigurations.mac-personal;
  macPersonal = macPersonalSystem.config;
  macPersonalAgenix = lib.findFirst (
    p: (p.pname or "") == "agenix"
  ) (throw "mac-personal installs no agenix package") macPersonal.environment.systemPackages;
  policyFile = nixos.environment.etc."t3code/policy.json".source;
  t3Home = import ../modules/home-manager/t3code.nix {
    config.home.homeDirectory = ".";
    lib = lib // inputs.home-manager-unstable-nixos.lib;
    inherit pkgs;
  };
  t3ClientSettingsScript = pkgs.writeShellScript "t3-client-settings" ''
    set -euo pipefail
    ${t3Home.home.activation.t3ClientSettings.data}
  '';
  t3KeybindingsScript = pkgs.writeShellScript "t3-keybindings" ''
    set -euo pipefail
    ${t3Home.home.activation.t3Keybindings.data}
  '';
in
assert nixos.environment.etc ? "t3code/policy.json";
assert
  nixos.users.users.test.openssh.authorizedKeys.keys == (import ../lib/ssh-keys.nix).administrators;
assert !nixos.documentation.nixos.enable;
assert !nixos.documentation.doc.enable;
assert !nixos.documentation.info.enable;
assert nixos.documentation.man.enable;
assert lib.all (
  pkg:
  !(builtins.elem (pkg.pname or "") [
    "ffmpeg"
    "dive"
  ])
) kiuas.environment.systemPackages;
assert lib.all
  (
    cfg:
    cfg.hardware.graphics.enable32Bit == cfg.programs.steam.enable
    && cfg.services.pipewire.alsa.support32Bit == cfg.hardware.graphics.enable32Bit
    && !cfg.services.printing.enable
    && cfg.services.avahi.enable
    && cfg.services.avahi.nssmdns4
    && !(cfg.systemd.services ? cups)
    && !(cfg.systemd.sockets ? cups)
    && !(cfg.systemd.services ? cups-browsed)
  )
  [
    kiuas
    inputs.self.nixosConfigurations.frame-work.config
  ];
assert !kiuas.programs.firefox.enable;
assert !inputs.self.nixosConfigurations.frame-work.config.programs.firefox.enable;
assert lib.all
  (
    c:
    let
      user = c.users.users.kahlstrm;
      home = c.home-manager.users.kahlstrm;
      isBtop = p: (p.pname or "") == "btop";
      expected = if c.networking.hostName == "kiuas" then pkgs.btop else pkgs.btop-rocm;
    in
    map toString (builtins.filter isBtop c.environment.systemPackages) == [ (toString expected) ]
    && !lib.any isBtop (user.packages ++ home.home.packages)
    && home.programs.btop.enable
  )
  [
    kiuas
    inputs.self.nixosConfigurations.frame-work.config
    pannu
  ];
assert lib.all
  (
    c:
    let
      home = c.home-manager.users.kahlstrm;
    in
    home.programs.git.enable
    && !(home.programs.git.settings ? diff.external)
    && !home.programs.gh.enable
    && !home.programs.mergiraf.enable
    && !(home.xdg.configFile ? "ghostty/config")
  )
  [
    (server "zima")
    (server "poenttoe")
  ];
assert
  let
    matchesRole =
      c:
      {
        dev ? false,
        cloud ? false,
        docker ? false,
      }:
      let
        home = builtins.head (builtins.attrValues c.home-manager.users);
        aliases = home.programs.zsh.shellAliases;
        rc = home.home.file.".config/zsh/.zshrc".text;
        has = name: lib.any (p: (p.pname or "") == name) c.environment.systemPackages;
      in
      lib.all (name: has name == cloud) [
        "kubectl"
        "tflint"
        "tenv"
      ]
      && (aliases ? k) == cloud
      && (c.environment.variables ? TENV_AUTO_INSTALL) == cloud
      && lib.hasInfix "terraform.plugin.zsh" rc == cloud
      && has "gh" == dev
      && (aliases ? ghco) == dev
      && home.programs.git.lfs.enable == dev
      && home.programs.gh.enable == dev
      && (aliases ? dcup) == docker
      && lib.hasInfix "docker-aliases.plugin.zsh" rc == docker;
  in
  matchesRole kiuas {
    dev = true;
    cloud = true;
  }
  && matchesRole inputs.self.nixosConfigurations.frame-work.config {
    dev = true;
    cloud = true;
  }
  && matchesRole pannu {
    dev = true;
    docker = true;
  }
  && matchesRole (server "zima") { }
  && matchesRole (server "poenttoe") { }
  && matchesRole macPersonal {
    dev = true;
    cloud = true;
    docker = true;
  }
  && matchesRole inputs.self.darwinConfigurations.mac-work.config {
    dev = true;
    cloud = true;
    docker = true;
  };
assert dockerDisabled kiuas;
assert dockerDisabled inputs.self.nixosConfigurations.frame-work.config;
assert
  let
    home = pannu.home-manager.users.kahlstrm;
  in
  home.programs.git.settings ? diff.external
  && home.programs.mergiraf.enable
  && !(home.xdg.configFile ? "ghostty/config")
  && !(home.xdg.configFile ? "ghostty/linux-keybinds");
assert
  let
    home = pannu.home-manager.users.kahlstrm;
    packages = pannu.environment.systemPackages ++ home.programs.neovim.extraPackages;
    has = name: lib.any (p: (p.pname or "") == name) packages;
  in
  home.programs.neovim.enable
  && home.programs.direnv.enable
  && has "pnpm"
  && !(lib.any has [
    "go"
    "gcc-wrapper"
    "rustup"
    "uv"
    "gopls"
    "rust-analyzer"
    "nixd"
  ]);
assert dockerEnabled pannu;
assert pannu.jovian.steam.enable && pannu.services.sunshine.enable;
assert pannu.hardware.steam-hardware.enable;
# Gamescope’s HTTP handler resolves steam on the gaming user’s PATH.
assert lib.any (pkg: lib.getName pkg == "steam") pannu.users.users.steam-machine.packages;
assert lib.elem 27036 pannu.networking.firewall.allowedUDPPorts;
assert lib.elem 27040 pannu.networking.firewall.allowedTCPPorts;
assert
  !(lib.any (
    pkg: lib.getName pkg == "steam" || lib.getName pkg == "steam-run"
  ) pannu.environment.systemPackages);
assert pannu.hardware.graphics.enable32Bit && pannu.services.pipewire.alsa.support32Bit;
assert !(pannu.systemd.services ? inputplumber);
assert lib.all
  (cfg: !(cfg.environment.etc ? npmrc) && !(cfg.environment.variables ? NPM_CONFIG_GLOBALCONFIG))
  [
    kiuas
    macPersonal
    (server "poenttoe")
    (server "zima")
  ];
assert lib.all
  (
    name:
    let
      cfg = server name;
    in
    dockerDisabled cfg && !cfg.programs.npm.enable && !cfg.programs.nix-ld.enable
  )
  [
    "poenttoe"
    "zima"
  ];
# The panel can wake without authentication before the independent lock deadline.
assert
  map (step: step.action) (lib.filter (step: step.enabled) idleActions) == [
    "screen_off"
    "lock"
  ];
assert !kiuas.home-manager.users.kahlstrm.manual.manpages.enable;
assert idle.behavior.screen-off.timeout < idle.behavior.lock.timeout;
assert
  idle.behavior.screen-off.locked_timeout > 0
  && idle.behavior.screen-off.locked_timeout < idle.behavior.screen-off.timeout;

assert !macPersonal.home-manager.users.kalski.manual.manpages.enable;
# Darwin hosts must build agenix from their own Darwin pkgs, not inputs.agenix's NixOS nixpkgs.
assert macPersonalSystem.pkgs ? agenix;
assert macPersonalAgenix.drvPath == macPersonalSystem.pkgs.agenix.drvPath;
assert lib.hasInfix ''"/Library/Application Support/T3Code/policy.json"''
  darwin.system.activationScripts.extraActivation.text;
assert lib.hasInfix "file:///Applications/T3%20Code%20(Beta).app/"
  darwin.system.activationScripts.postActivation.text;
pkgs.runCommand "system-configs-contracts" { nativeBuildInputs = [ pkgs.jq ]; } ''
  # Eval hygiene: avoid redundant nixpkgs imports and cross-channel flake .packages references.
  if grep -REn 'import[[:space:]]+.*nixpkgs' ${../lib} ${../modules}; then
    echo "lib/ and modules/ must not import nixpkgs directly" >&2
    exit 1
  fi
  if grep -REn 'inputs\.[A-Za-z0-9_-]+\.packages\.' ${../modules}; then
    echo "modules/ must reuse host pkgs instead of flake .packages" >&2
    exit 1
  fi

  # Makefile: test target uses nh os test on Linux and never calls nonexistent darwin-rebuild test.
  grep -Fq 'nh os test' ${../Makefile} || {
    echo "Makefile test target should use nh os test when nh is available" >&2
    exit 1
  }
  if grep -Fq 'darwin-rebuild test' ${../Makefile}; then
    echo "darwin-rebuild has no test action" >&2
    exit 1
  fi

  # Share the dependency tree without mirroring every file into the desktop wrapper.
  test ${t3Desktop}/libexec -ef ${t3code.unwrapped}/libexec
  test -f ${t3Desktop}/share/applications/t3code.desktop
  HOME=$TMPDIR ${t3Desktop}/bin/t3 --version

  # html_preview: T3 cannot run the browser it downloads on NixOS, so each wrapper supplies one that renders.
  for program in ${t3Desktop}/bin/*; do
    browser=$(${pkgs.binutils}/bin/strings "$program" | sed -n "s/^ *--set-default 'T3CODE_PREVIEW_BROWSER_PATH' '\\(.*\\)'$/\\1/p" | grep -m1 .) || { echo "$program sets no preview browser" >&2; exit 1; }
    HOME=$TMPDIR "$browser" --no-sandbox --dump-dom 'data:text/html,<p>rendered</p>' | grep -q rendered
  done

  HOME=$TMPDIR ${t3Server}/bin/t3 policy check ${policyFile}
  jq -e '.limits.telemetry == false' ${policyFile}

  # T3 client settings: creates file on fresh home and preserves other keys on merge.
  mkdir -p "$TMPDIR/client-fresh"
  (cd "$TMPDIR/client-fresh" && ${t3ClientSettingsScript})
  jq -e '. == {confirmTerminalClose: false}' "$TMPDIR/client-fresh/.t3/userdata/client-settings.json"

  mkdir -p "$TMPDIR/client-existing/.t3/userdata"
  printf '%s\n' '{"confirmTerminalClose":true,"fontSizeTerminal":12}' > "$TMPDIR/client-existing/.t3/userdata/client-settings.json"
  (cd "$TMPDIR/client-existing" && ${t3ClientSettingsScript})
  jq -e '.confirmTerminalClose == false and .fontSizeTerminal == 12' "$TMPDIR/client-existing/.t3/userdata/client-settings.json"

  mkdir -p "$TMPDIR/client-legacy/.t3/userdata"
  printf '%s\n' '{"settings":{"confirmTerminalClose":true,"fontSizeTerminal":12}}' > "$TMPDIR/client-legacy/.t3/userdata/client-settings.json"
  (cd "$TMPDIR/client-legacy" && ${t3ClientSettingsScript})
  jq -e '(has("settings") | not) and .confirmTerminalClose == false and .fontSizeTerminal == 12' "$TMPDIR/client-legacy/.t3/userdata/client-settings.json"

  # T3 keybindings: fresh home seeds split overrides without touching other commands.
  mkdir -p "$TMPDIR/kb-fresh"
  (cd "$TMPDIR/kb-fresh" && ${t3KeybindingsScript})
  jq -e 'length == 5
    and any(.[] ; .command == "terminal.split" and .key == "cmd+d" and .when == "terminalFocus && isMac")
    and any(.[] ; .command == "terminal.split" and .key == "ctrl+alt+d" and .when == "terminalFocus && !isMac")
    and any(.[] ; .command == "terminal.splitVertical" and .key == "cmd+shift+d" and .when == "terminalFocus && isMac")
    and any(.[] ; .command == "terminal.splitVertical" and .key == "ctrl+alt+shift+d" and .when == "terminalFocus && !isMac")
    and ([.[] | select(.command == "terminal.close")] == [{"key":"cmd+w","command":"terminal.close","when":"terminalFocus && isMac"}])' \
    "$TMPDIR/kb-fresh/.t3/userdata/keybindings.json"

  # Existing keybindings: replaces split and close commands, keeps new and custom rules, and is idempotent.
  mkdir -p "$TMPDIR/kb-existing/.t3/userdata"
  cat > "$TMPDIR/kb-existing/.t3/userdata/keybindings.json" <<'EOF'
  [
    {"key":"mod+d","command":"terminal.split","when":"terminalFocus"},
    {"key":"mod+shift+d","command":"terminal.splitVertical","when":"terminalFocus"},
    {"key":"mod+n","command":"terminal.new","when":"terminalFocus"},
    {"key":"mod+w","command":"terminal.close","when":"terminalFocus"},
    {"key":"alt+x","command":"custom.action"}
  ]
  EOF
  (cd "$TMPDIR/kb-existing" && ${t3KeybindingsScript})
  cp "$TMPDIR/kb-existing/.t3/userdata/keybindings.json" "$TMPDIR/kb-after-first.json"
  (cd "$TMPDIR/kb-existing" && ${t3KeybindingsScript})
  diff -u "$TMPDIR/kb-after-first.json" "$TMPDIR/kb-existing/.t3/userdata/keybindings.json"
  jq -e 'length == 7
    and ([.[] | select(.command == "terminal.split")] | length == 2)
    and ([.[] | select(.command == "terminal.splitVertical")] | length == 2)
    and any(.[] ; .command == "terminal.new" and .key == "mod+n")
    and ([.[] | select(.command == "terminal.close")] == [{"key":"cmd+w","command":"terminal.close","when":"terminalFocus && isMac"}])
    and any(.[] ; .command == "custom.action" and .key == "alt+x")' \
    "$TMPDIR/kb-existing/.t3/userdata/keybindings.json"

  # Malformed or non-array keybindings.json is left untouched without aborting activation.
  mkdir -p "$TMPDIR/kb-bad/.t3/userdata"
  printf '%s\n' '{"not":"an array"}' > "$TMPDIR/kb-bad/.t3/userdata/keybindings.json"
  (cd "$TMPDIR/kb-bad" && ${t3KeybindingsScript})
  test "$(cat "$TMPDIR/kb-bad/.t3/userdata/keybindings.json")" = '{"not":"an array"}'

  touch "$out"
''
