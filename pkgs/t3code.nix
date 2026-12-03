# T3 Code 0.1.13 until nixpkgs ships it
{
  lib,
  stdenv,
  t3code,
  fetchFromGitHub,
  ps ? null,
  darwin ? null,
}:
let
  needsBump = !lib.versionAtLeast t3code.version "0.1.13";
  isDarwin = stdenv.hostPlatform.isDarwin;
  unwrapped =
    if !needsBump then
      t3code.unwrapped
    else
      t3code.unwrapped.overrideAttrs (
        finalAttrs: old: {
          version = "0.1.13";
          src = fetchFromGitHub {
            owner = "pingdotgg";
            repo = "t3code";
            tag = "v${finalAttrs.version}";
            hash = "sha256-Frk9YQmkR5MrIo0+eMmYqFkit/Y2tf3JkOXy1c6srbs=";
          };
          pnpmDeps = old.pnpmDeps.overrideAttrs {
            outputHash = "sha256-5ncmrXOIU3sxrB6XaauC/6PPL4YyHaUO62ST1y1O2B8=";
          };
        }
      );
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
    });
  };
in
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
  }
