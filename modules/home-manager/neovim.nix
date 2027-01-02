{
  config,
  lib,
  pkgs,
  toolchainEnabled,
  flakeRoot,
  ...
}:
let
  cfg = config.local.neovim;

  # nvim-lspconfig's `tsc` probes `tsc` then `tsgo` for TypeScript >= 7.
  # Exposing `tsgo -> pkgs.typescript/bin/tsc` keeps project-local TS 7+ first
  # and avoids clobbering older TS 5 `tsc` on PATH while ensuring LSP fallback.
  tsgoFallback = pkgs.runCommand "tsgo-fallback" { } ''
    mkdir -p $out/bin
    ln -s ${lib.getExe' pkgs.typescript "tsc"} $out/bin/tsgo
  '';

  kotlinLanguageServer = pkgs.kotlin-language-server.override {
    maven = pkgs.maven.override { jdk_headless = pkgs.jdk; };
  };
in
{
  options.local.neovim.jvmLsp.enable =
    lib.mkEnableOption "Java and Kotlin language servers in Neovim";

  config = {
    xdg.configFile."nvim".source = flakeRoot + /config/nvim;

    programs.neovim = {
      enable = true;
      defaultEditor = true;
      vimAlias = true;
      vimdiffAlias = true;
      package = pkgs.neovim-unwrapped;
      withPython3 = false;
      withRuby = false;
      # Keep single directory symlink at ~/.config/nvim without clobbering existing hosts;
      # generated provider/runtime settings load via wrapper --cmd before init.lua.
      sideloadInitLua = true;
      initLua = lib.optionalString toolchainEnabled ''
        vim.g.nix_rust_analyzer = ${builtins.toJSON (lib.getExe pkgs.rust-analyzer)}
      '';

      plugins = with pkgs.vimPlugins; [
        # UI
        which-key-nvim
        {
          plugin = nvim-web-devicons;
          optional = true;
        }

        # Navigation & Files
        oil-nvim
        telescope-nvim
        plenary-nvim
        telescope-fzf-native-nvim
        telescope-ui-select-nvim

        # Editing & Git
        gitsigns-nvim
        mini-ai
        vim-surround
        vim-repeat
        nvim-autopairs
        vim-sleuth
        auto-session

        # Treesitter, LSP & Formatting
        (nvim-treesitter.withPlugins (
          p: with p; [
            bash
            c
            css
            diff
            glsl
            go
            graphql
            groovy
            html
            java
            javascript
            json
            kotlin
            lua
            luadoc
            markdown
            markdown_inline
            nix
            proto
            python
            query
            rust
            svelte
            terraform
            thrift
            toml
            tsx
            typescript
            vim
            vimdoc
            yaml
          ]
        ))
        nvim-treesitter-context
        nvim-ts-autotag
        nvim-lspconfig
        conform-nvim
      ];

      extraPackages =
        with pkgs;
        [
          # Base tools (already in corePackages; listed for self-contained wrapper/tests)
          git
          ripgrep
          fd
        ]
        ++ lib.optionals toolchainEnabled [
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
        ]
        ++ lib.optionals cfg.jvmLsp.enable [
          jdt-language-server
          kotlinLanguageServer
        ];
    };
  };
}
