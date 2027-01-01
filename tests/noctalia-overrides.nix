{ pkgs }:
let
  check = import ../lib/noctalia-overrides.nix { inherit pkgs; };
in
pkgs.runCommand "noctalia-overrides-test" { } ''
  cat > managed.toml <<'TOML'
  [shell.launcher]
  categories = false
  pinned = ["one", "two"]
  TOML
  # A system-wide config must not change the built-in comparison baseline.
  export XDG_CONFIG_DIRS="$PWD/system"
  mkdir -p "$XDG_CONFIG_DIRS/noctalia"
  printf "[shell.launcher]\nlayout = \"simple\"\n" > "$XDG_CONFIG_DIRS/noctalia/config.toml"
  report() {
    ${pkgs.runtimeShell} -o pipefail -c ${pkgs.lib.escapeShellArg check} -- managed.toml local.toml
  }
  test -z "$(report)"
  cat > local.toml <<'TOML'
  [shell.launcher]
  categories = true
  pinned = ["two", "one"]
  layout = "simple"
  show_icons = true
  [shell.animation]
  speed = 3.75
  [wallpaper.last]
  path = "private"
  TOML
  cp local.toml before
  report > warnings
  cat warnings
  grep -F 'Nix conflict: shell.launcher.categories (false -> true)' warnings
  grep -F 'Nix conflict: shell.launcher.pinned' warnings
  grep -F 'Non-default: shell.launcher.layout' warnings
  grep -F 'Non-default: shell.animation.speed' warnings
  test "$(wc -l < warnings)" = 4
  cmp before local.toml
  cp managed.toml local.toml
  test -z "$(report)"
  echo '[invalid' > local.toml
  if report > warnings 2> errors; then exit 1; fi
  test -s errors
  test ! -s warnings
  touch "$out"
''
