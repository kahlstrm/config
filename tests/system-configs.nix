# Contracts for the generic Darwin and NixOS system modules.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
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
  t3code = pkgs.callPackage ../pkgs/t3code.nix { };
  t3Server = pkgs.callPackage ../pkgs/t3code-server {
    t3code-unwrapped = t3code.unwrapped;
    resourceMonitor = t3code.resourceMonitor;
  };
  # The T3 desktop package a Linux GUI machine installs.
  t3Desktop =
    lib.findFirst (p: lib.hasPrefix "t3code" (p.name or "")) (throw "frame-work installs no T3 package")
      inputs.self.nixosConfigurations.frame-work.config.environment.systemPackages;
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
assert lib.hasInfix ''"/Library/Application Support/T3Code/policy.json"''
  darwin.system.activationScripts.extraActivation.text;
assert lib.hasInfix "file:///Applications/T3%20Code%20(Beta).app/"
  darwin.system.activationScripts.postActivation.text;
pkgs.runCommand "system-configs-contracts" { nativeBuildInputs = [ pkgs.jq ]; } ''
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
