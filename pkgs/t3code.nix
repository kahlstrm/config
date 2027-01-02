# T3 Code 0.1.18 until nixpkgs ships it
{
  lib,
  stdenv,
  t3code,
  fetchFromGitHub,
  applyPatches,
  playwright-driver,
  runCommand,
  makeBinaryWrapper,
  ps ? null,
  darwin ? null,
}:
let
  needsBump = !lib.versionAtLeast t3code.version "0.1.18";
  isDarwin = stdenv.hostPlatform.isDarwin;
  isLinux = stdenv.hostPlatform.isLinux;
  unwrapped =
    if !needsBump then
      t3code.unwrapped
    else
      t3code.unwrapped.overrideAttrs (
        finalAttrs: old: {
          version = "0.1.18";
          # Patched in src so the pnpm dependency fetch sees the same lockfile as the build.
          src = applyPatches {
            name = "t3code-${finalAttrs.version}-source";
            src = fetchFromGitHub {
              owner = "pingdotgg";
              repo = "t3code";
              tag = "v${finalAttrs.version}";
              hash = "sha256-XZCFcfX3hXEYxmWjqo+18tLf/pGuvkUye1K8WXK9L04=";
            };
            # Older nixpkgs (darwin) keep undici as `catalog:` in the manifest, so its pnpm needs
            # the catalog reference in the lockfile too; newer nixpkgs pin it in prePnpmInstall.
            patches = lib.optional (!(old ? prePnpmInstall)) ./t3code-lockfile-undici-catalog.patch;
          };
          pnpmDeps = old.pnpmDeps.overrideAttrs {
            outputHash = "sha256-17nEz52MVS4lZkP5sPaOuLJAxJvj8AUhn0M5lm3eUZA=";
          };
          # v0.1.14+ already binds apps/web/vite.config.ts to 127.0.0.1 upstream.
          postPatch =
            builtins.replaceStrings
              [
                ''
                  substituteInPlace apps/web/vite.config.ts \
                    --replace-fail 'const host = explicitHost || "localhost";' \
                                   'const host = explicitHost || "127.0.0.1";'
                ''
              ]
              [ "" ]
              (old.postPatch or "");
        }
      );
  # Downloaded preview browsers lack the libraries NixOS does not expose to them.
  previewBrowser =
    let
      platform = if stdenv.hostPlatform.isAarch64 then "linux-arm64" else "linux64";
    in
    "${playwright-driver.components.chromium-headless-shell}/chrome-headless-shell-${platform}/chrome-headless-shell";
  patched = t3code.override {
    t3code-unwrapped = unwrapped.overrideAttrs (old: {
      patches = old.patches or [ ] ++ [
        # Lets the host provide the preview browser instead of T3 downloading one,
        # which needs libraries NixOS does not expose to downloaded binaries.
        ./t3code-preview-browser-path.patch
        # Wake PR watches on new comments, not edits; review bots rewrite summaries
        # in place (pingdotgg/t3code#36046).
        ./t3code-pr-watch-ignore-edits.patch
      ];
      # The strip hook starts one process per file. These cannot hold object code, and are
      # nearly all of node_modules.
      stripExclude =
        (old.stripExclude or [ ])
        ++ map (extension: "*.${extension}") [
          "cjs"
          "cpp"
          "css"
          "cts"
          "flow"
          "h"
          "html"
          "js"
          "json"
          "jsx"
          "kt"
          "map"
          "md"
          "mdx"
          "mjs"
          "mm"
          "mts"
          "svg"
          "swift"
          "ts"
          "tsx"
          "txt"
          "xml"
          "yaml"
          "yml"
          "zst"
        ];
    });
  };
  bumped =
    if !needsBump then
      patched
    else
      patched.override {
        t3code-resource-monitor = patched.resourceMonitor.overrideAttrs (old: {
          cargoDeps = old.cargoDeps.overrideAttrs (oldDeps: {
            vendorStaging = oldDeps.vendorStaging.overrideAttrs {
              outputHash = "sha256-QartZALjE2BxgfKcV3CJjtG6oSNE/Vcbz2ESx1UrRbk=";
            };
          });
          # mac_process_identities::reports_the_same_process_group_and_start_second_as_ps
          # invokes `ps` and BSD `date -r`, which are not in the macOS Nix sandbox PATH.
          # Restore PATH afterwards so shell_cmds' BSD `find` does not shadow GNU find in fixupPhase.
          preCheck =
            (old.preCheck or "")
            + lib.optionalString isDarwin ''
              _t3SavedPath="$PATH"
              export PATH="${ps}/bin:${darwin.shell_cmds}/bin:$PATH"
            '';
          postCheck =
            (old.postCheck or "")
            + lib.optionalString isDarwin ''
              export PATH="$_t3SavedPath"
            '';
        });
      };
in
bumped.overrideAttrs (old: {
  passthru =
    old.passthru
    // lib.optionalAttrs isLinux {
      # The unwrapped desktop app that Linux GUI machines install, plus the preview
      # browser its server child inherits.
      desktop =
        runCommand "t3code-desktop-${bumped.version}"
          {
            nativeBuildInputs = [ makeBinaryWrapper ];
          }
          ''
            # Only bin needs individual links for wrapProgram.
            mkdir -p "$out/bin"
            shopt -s dotglob
            for entry in ${bumped.unwrapped}/*; do
              if [[ $entry != */bin ]]; then
                ln -s "$entry" "$out/"
              fi
            done
            ln -s ${bumped.unwrapped}/bin/* "$out/bin/"
            for program in "$out/bin"/*; do
              wrapProgram "$program" --set-default T3CODE_PREVIEW_BROWSER_PATH ${previewBrowser}
            done
          '';
    };
})
