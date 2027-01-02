{ lib, pkgs, ... }:
let
  # nvim-lspconfig's `tsc` probes `tsc` then `tsgo` for TypeScript >= 7.
  # Exposing `tsgo -> pkgs.typescript/bin/tsc` keeps project-local TS 7+ first
  # and avoids clobbering older TS 5 `tsc` on PATH while ensuring LSP fallback.
  tsgoFallback = pkgs.runCommand "tsgo-fallback" { } ''
    mkdir -p $out/bin
    ln -s ${lib.getExe' pkgs.typescript "tsc"} $out/bin/tsgo
  '';

in
{
  programs.neovim = {
    initLua = ''
      vim.g.nix_rust_analyzer = ${builtins.toJSON (lib.getExe pkgs.rust-analyzer)}
    '';

    extraPackages = with pkgs; [
      nixd
      nixfmt
      typescript
      tsgoFallback
      oxlint
      tsgolint
      oxfmt
      gopls
      terraform-ls
      lua-language-server
      stylua
      ty
      ruff
      rust-analyzer
    ];
  };
}
