# Contracts and runtime behavior tests for Antigravity terminal sandbox settings.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
  mkScript = import ../lib/antigravity-settings.nix;
  jq = lib.getExe pkgs.jq;

  evalHome =
    {
      hmInput,
      pkgsInput,
      nixIndexInput,
      system,
      username,
      homeDirectory,
      isDarwin,
      guiEnabled,
      devEnabled,
    }:
    let
      hmPkgs = pkgsInput.legacyPackages.${system};
    in
    (hmInput.lib.homeManagerConfiguration {
      pkgs = hmPkgs;
      extraSpecialArgs = {
        inherit
          devEnabled
          guiEnabled
          isDarwin
          ;
        isLinux = !isDarwin;
        currentSystemName = "test-${if isDarwin then "darwin" else "linux"}";
        currentSystemUser = username;
        currentSystemEmail = "test@example.com";
        personalEmail = "test@example.com";
        nix-index-database = nixIndexInput;
        useOutOfStoreSymlink = false;
        pkgs-unstable = hmPkgs;
        flakeRoot = ../.;
      };
      modules = [
        ../modules/home-manager
        {
          home.username = username;
          home.homeDirectory = homeDirectory;
        }
      ];
    }).config;

  darwinHome = evalHome {
    hmInput = inputs.home-manager-unstable-darwin;
    pkgsInput = inputs.nixpkgs-unstable-darwin;
    nixIndexInput = inputs.nix-index-database-darwin;
    system = "aarch64-darwin";
    username = "kahlstrm";
    homeDirectory = "/Users/kahlstrm";
    isDarwin = true;
    guiEnabled = true;
    devEnabled = true;
  };

  linuxHeadlessHome = evalHome {
    hmInput = inputs.home-manager-unstable-nixos;
    pkgsInput = inputs.nixpkgs-unstable-nixos;
    nixIndexInput = inputs.nix-index-database-nixos;
    system = "x86_64-linux";
    username = "kahlstrm";
    homeDirectory = "/home/kahlstrm";
    isDarwin = false;
    guiEnabled = false;
    devEnabled = false;
  };

  darwinActivation = darwinHome.home.activation.antigravitySettings;
  linuxActivation = linuxHeadlessHome.home.activation.antigravitySettings;

  sampleAllow = [
    "read_file(/etc/profiles/per-user/tester)"
    "read_file(/nix/store)"
    "read_file(/run/current-system/sw)"
    "read_file(/private/etc/profiles/per-user/tester)"
  ];

  scriptFresh = mkScript {
    inherit lib jq;
    home = "case-fresh";
    allow = sampleAllow;
  };
  scriptMerge = mkScript {
    inherit lib jq;
    home = "case-merge";
    allow = sampleAllow;
  };
  scriptMulti = mkScript {
    inherit lib jq;
    home = "case-multi";
    allow = sampleAllow;
  };
  scriptCorrupt = mkScript {
    inherit lib jq;
    home = "case-corrupt";
    allow = sampleAllow;
  };
  scriptSpaces = mkScript {
    inherit lib jq;
    home = "case with spaces";
    allow = sampleAllow;
  };
in
assert darwinActivation.after == [ "writeBoundary" ];
assert lib.hasInfix ''if [ -z "''${DRY_RUN:-}" ]; then'' darwinActivation.data;
assert lib.hasInfix "read_file(/etc/profiles/per-user/kahlstrm)" darwinActivation.data;
assert lib.hasInfix "read_file(/private/etc/profiles/per-user/kahlstrm)" darwinActivation.data;
assert lib.hasInfix "read_file(/nix/store)" darwinActivation.data;
assert lib.hasInfix "read_file(/run/current-system/sw)" darwinActivation.data;
assert lib.hasInfix "/Users/kahlstrm/.gemini/antigravity-cli/settings.json" darwinActivation.data;

assert linuxActivation.after == [ "writeBoundary" ];
assert lib.hasInfix "read_file(/etc/profiles/per-user/kahlstrm)" linuxActivation.data;
assert !(lib.hasInfix "read_file(/private/etc/profiles/per-user/" linuxActivation.data);
assert lib.hasInfix "read_file(/nix/store)" linuxActivation.data;
assert lib.hasInfix "read_file(/run/current-system/sw)" linuxActivation.data;
assert lib.hasInfix "/home/kahlstrm/.gemini/antigravity-cli/settings.json" linuxActivation.data;

pkgs.runCommand "antigravity-settings-tests"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.jq
    ];
  }
  ''
    set -euo pipefail

    expected_allow=${lib.escapeShellArg (builtins.toJSON (lib.sort (a: b: a < b) sampleAllow))}

    assert_regular_writable() {
      [ -f "$1" ]
      [ ! -L "$1" ]
      [ -w "$1" ]
    }

    # 1. Fresh HOME with 0 T3 profile directories.
    mkdir -p case-fresh
    ${scriptFresh}
    fresh_cli="case-fresh/.gemini/antigravity-cli/settings.json"
    assert_regular_writable "$fresh_cli"
    jq -e --argjson expected "$expected_allow" '.permissions.allow == $expected' "$fresh_cli" >/dev/null
    [ ! -e "case-fresh/.t3" ]

    # 2. Non-hostile merge preserving existing keys and permissions without duplicates.
    mkdir -p case-merge/.gemini/antigravity-cli
    cat > case-merge/.gemini/antigravity-cli/settings.json <<'EOF'
    {
      "gcp": { "project": "demo-project" },
      "model": "gemini-2.5-pro",
      "trustedWorkspaces": ["/tmp/work"],
      "permissions": {
        "allow": ["read_file(/custom/path)", "read_file(/nix/store)"],
        "deny": ["run_command(rm -rf /)"],
        "ask": ["write_file(/etc)"]
      }
    }
    EOF
    ${scriptMerge}
    merge_cli="case-merge/.gemini/antigravity-cli/settings.json"
    assert_regular_writable "$merge_cli"
    jq -e '
      .gcp.project == "demo-project"
      and .model == "gemini-2.5-pro"
      and .trustedWorkspaces == ["/tmp/work"]
      and .permissions.deny == ["run_command(rm -rf /)"]
      and .permissions.ask == ["write_file(/etc)"]
      and (.permissions.allow | index("read_file(/custom/path)") != null)
      and (.permissions.allow | index("read_file(/etc/profiles/per-user/tester)") != null)
      and (.permissions.allow | index("read_file(/private/etc/profiles/per-user/tester)") != null)
      and (.permissions.allow | index("read_file(/nix/store)") != null)
      and (.permissions.allow | index("read_file(/run/current-system/sw)") != null)
      and (.permissions.allow | length) == 5
    ' "$merge_cli" >/dev/null

    # 3. Multiple T3 Code hashed profile dirs (existing file + empty profile dir) and idempotency.
    mkdir -p \
      case-multi/.t3/userdata/providers/antigravity/hash-aaa/antigravity-acp \
      case-multi/.t3/userdata/providers/antigravity/hash-bbb/antigravity-acp
    cat > case-multi/.t3/userdata/providers/antigravity/hash-aaa/antigravity-acp/settings.json <<'EOF'
    {
      "model": "acp-custom",
      "permissions": {
        "allow": ["read_file(/existing/acp)"]
      }
    }
    EOF
    ${scriptMulti}
    multi_cli="case-multi/.gemini/antigravity-cli/settings.json"
    multi_aaa="case-multi/.t3/userdata/providers/antigravity/hash-aaa/antigravity-acp/settings.json"
    multi_bbb="case-multi/.t3/userdata/providers/antigravity/hash-bbb/antigravity-acp/settings.json"
    assert_regular_writable "$multi_cli"
    assert_regular_writable "$multi_aaa"
    assert_regular_writable "$multi_bbb"
    jq -e '
      .model == "acp-custom"
      and (.permissions.allow | index("read_file(/existing/acp)") != null)
      and (.permissions.allow | index("read_file(/nix/store)") != null)
      and (.permissions.allow | length) == 5
    ' "$multi_aaa" >/dev/null
    jq -e --argjson expected "$expected_allow" '.permissions.allow == $expected' "$multi_bbb" >/dev/null

    cp "$multi_cli" multi_cli.before
    cp "$multi_aaa" multi_aaa.before
    cp "$multi_bbb" multi_bbb.before
    ${scriptMulti}
    diff -u multi_cli.before "$multi_cli"
    diff -u multi_aaa.before "$multi_aaa"
    diff -u multi_bbb.before "$multi_bbb"

    # 4. Corrupt, multi-object, NaN, and symlinked settings files are left byte-for-byte untouched.
    mkdir -p \
      case-corrupt/.gemini/antigravity-cli \
      case-corrupt/.t3/userdata/providers/antigravity/hash-bad/antigravity-acp \
      case-corrupt/.t3/userdata/providers/antigravity/hash-multi/antigravity-acp \
      case-corrupt/.t3/userdata/providers/antigravity/hash-nan/antigravity-acp \
      case-corrupt/.t3/userdata/providers/antigravity/hash-link/antigravity-acp
    printf '%s\n' '{not valid json' > case-corrupt/.gemini/antigravity-cli/settings.json
    printf '%s\n' '{also broken' > case-corrupt/.t3/userdata/providers/antigravity/hash-bad/antigravity-acp/settings.json
    printf '{"model":"first"}\n{"model":"second"}\n' > case-corrupt/.t3/userdata/providers/antigravity/hash-multi/antigravity-acp/settings.json
    printf '{"gcp":{"value":NaN}}\n' > case-corrupt/.t3/userdata/providers/antigravity/hash-nan/antigravity-acp/settings.json
    printf '{"model":"linked"}\n' > case-corrupt/linked-target.json
    ln -s "$PWD/case-corrupt/linked-target.json" case-corrupt/.t3/userdata/providers/antigravity/hash-link/antigravity-acp/settings.json
    cp case-corrupt/.gemini/antigravity-cli/settings.json corrupt_cli.before
    cp case-corrupt/.t3/userdata/providers/antigravity/hash-bad/antigravity-acp/settings.json corrupt_bad.before
    cp case-corrupt/.t3/userdata/providers/antigravity/hash-multi/antigravity-acp/settings.json corrupt_multi.before
    cp case-corrupt/.t3/userdata/providers/antigravity/hash-nan/antigravity-acp/settings.json corrupt_nan.before
    cp case-corrupt/linked-target.json corrupt_link.before
    {
      ${scriptCorrupt}
    } 2> corrupt.stderr
    grep -Fq "case-corrupt/.gemini/antigravity-cli/settings.json is not valid JSON" corrupt.stderr
    grep -Fq "case-corrupt/.t3/userdata/providers/antigravity/hash-bad/antigravity-acp/settings.json is not valid JSON" corrupt.stderr
    grep -Fq "case-corrupt/.t3/userdata/providers/antigravity/hash-multi/antigravity-acp/settings.json is not valid JSON" corrupt.stderr
    grep -Fq "case-corrupt/.t3/userdata/providers/antigravity/hash-nan/antigravity-acp/settings.json is not valid JSON" corrupt.stderr
    grep -Fq "case-corrupt/.t3/userdata/providers/antigravity/hash-link/antigravity-acp/settings.json is a symlink" corrupt.stderr
    cmp -s corrupt_cli.before case-corrupt/.gemini/antigravity-cli/settings.json
    cmp -s corrupt_bad.before case-corrupt/.t3/userdata/providers/antigravity/hash-bad/antigravity-acp/settings.json
    cmp -s corrupt_multi.before case-corrupt/.t3/userdata/providers/antigravity/hash-multi/antigravity-acp/settings.json
    cmp -s corrupt_nan.before case-corrupt/.t3/userdata/providers/antigravity/hash-nan/antigravity-acp/settings.json
    [ -L case-corrupt/.t3/userdata/providers/antigravity/hash-link/antigravity-acp/settings.json ]
    cmp -s corrupt_link.before case-corrupt/linked-target.json

    # 5. HOME paths containing spaces still glob T3 profile directories cleanly.
    mkdir -p "case with spaces/.t3/userdata/providers/antigravity/hash-sp/antigravity-acp"
    ${scriptSpaces}
    jq -e --argjson expected "$expected_allow" '.permissions.allow == $expected' \
      "case with spaces/.t3/userdata/providers/antigravity/hash-sp/antigravity-acp/settings.json" >/dev/null

    touch "$out"
  ''
