{
  config,
  lib,
  pkgs,
  flakeRoot,
  ...
}:
let
  cfg = config.local.neovim;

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

      extraPackages = lib.mkMerge [
        (lib.mkBefore (
          with pkgs;
          [
            git
            ripgrep
            fd
          ]
        ))
        (lib.mkIf cfg.jvmLsp.enable (
          lib.mkAfter [
            pkgs.jdt-language-server
            kotlinLanguageServer
          ]
        ))
      ];
    };
  };
}
