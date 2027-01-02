{
  pkgs,
  lib,
  isDarwin,
  isLinux,
  ...
}:
let
  # Darwin Rust builds need libiconv on the linker search path.
  withLibiconv =
    compiler:
    compiler.override {
      extraBuildCommands = ''
        echo " -L${pkgs.libiconv}/lib" >> $out/nix-support/cc-ldflags
      '';
    };

in
{
  home-manager.sharedModules = [ ../home-manager/toolchain.nix ];
  environment.systemPackages =
    with pkgs;
    [
      rustup
      go
      uv
    ]
    ++ lib.optional isLinux gcc
    ++ lib.optionals isDarwin [
      (withLibiconv clang)
      (lib.lowPrio (withLibiconv gcc))
      dockutil
      cocoapods
      llvmPackages.bintools-unwrapped
      mise
    ];
}
