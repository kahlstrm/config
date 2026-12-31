# Contracts and headless runtime smoke tests for Nix-managed Neovim 0.13.
{ pkgs, inputs }:
let
  inherit (pkgs) lib;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  hmInput =
    if isDarwin then inputs.home-manager-unstable-darwin else inputs.home-manager-unstable-nixos;
  nixIndexInput =
    if isDarwin then inputs.nix-index-database-darwin else inputs.nix-index-database-nixos;

  mkHmConfig =
    {
      devEnabled,
      jvmLsp ? false,
    }:
    (hmInput.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        inherit isDarwin devEnabled;
        isLinux = !isDarwin;
        guiEnabled = true;
        currentSystemName = "test-${if isDarwin then "darwin" else "linux"}";
        currentSystemUser = "tester";
        currentSystemEmail = "test@example.com";
        personalEmail = "test@example.com";
        nix-index-database = nixIndexInput;
        useOutOfStoreSymlink = false;
        flakeRoot = ../.;
      };
      modules = [
        ../modules/home-manager
        {
          home.username = "tester";
          home.homeDirectory = if isDarwin then "/Users/tester" else "/home/tester";
          local.neovim.jvmLsp.enable = jvmLsp;
        }
      ];
    }).config;

  devHm = mkHmConfig { devEnabled = true; };
  baseHm = mkHmConfig { devEnabled = false; };
  jvmHm = mkHmConfig {
    devEnabled = true;
    jvmLsp = true;
  };

  kiuas = inputs.self.nixosConfigurations.kiuas.config;
  poenttoe = inputs.self.nixosConfigurations.poenttoe.config;
  zima = inputs.self.nixosConfigurations.zima.config;
  macWork = inputs.self.darwinConfigurations.mac-work.config;
  macPersonal = inputs.self.darwinConfigurations.mac-personal.config;

  devNvim = devHm.programs.neovim.finalPackage;
  baseNvim = baseHm.programs.neovim.finalPackage;
  devConfigDir = devHm.xdg.configFile."nvim".source;
  devPackDir = devHm.xdg.dataFile."nvim/site/pack/hm".source;
  baseConfigDir = baseHm.xdg.configFile."nvim".source;
  basePackDir = baseHm.xdg.dataFile."nvim/site/pack/hm".source;

  hasPkgName = name: list: lib.any (p: (p.pname or (lib.getName p)) == name) list;
in
# Eval contracts: store-managed Neovim on all mkSystem hosts, tiered extraPackages, no duplicate system neovim.
assert devHm.programs.neovim.enable;
assert devHm.programs.neovim.defaultEditor;
assert devHm.programs.neovim.vimAlias;
assert devHm.programs.neovim.sideloadInitLua;
assert devHm.xdg.dataFile ? "nvim/site/pack/hm";
assert baseHm.programs.neovim.enable;
assert baseHm.xdg.dataFile ? "nvim/site/pack/hm";
assert !(hasPkgName "nixd" baseHm.programs.neovim.extraPackages);
assert hasPkgName "nixd" devHm.programs.neovim.extraPackages;
assert !(hasPkgName "jdt-language-server" devHm.programs.neovim.extraPackages);
assert hasPkgName "jdt-language-server" jvmHm.programs.neovim.extraPackages;
assert hasPkgName "kotlin-language-server" jvmHm.programs.neovim.extraPackages;
assert poenttoe.home-manager.users.kahlstrm.programs.neovim.enable;
assert zima.home-manager.users.kahlstrm.programs.neovim.enable;
assert macWork.home-manager.users.kahlstrm.local.neovim.jvmLsp.enable;
assert !macPersonal.home-manager.users.kalski.local.neovim.jvmLsp.enable;
assert !kiuas.home-manager.users.kahlstrm.local.neovim.jvmLsp.enable;
assert !(hasPkgName "neovim" kiuas.environment.systemPackages);
pkgs.runCommand "neovim-startup-tests"
  {
    nativeBuildInputs = [
      pkgs.coreutils
    ];
  }
  ''
    set -euo pipefail

    run_nvim_check() {
      local mode="$1"
      local nvim_bin="$2"
      local cfg_dir="$3"
      local pack_dir="$4"
      local term_val="$5"
      local script_file="$6"

      local root="$TMPDIR/run-$mode-$term_val"
      mkdir -p "$root/home" "$root/config" "$root/data/nvim/site/pack" "$root/state" "$root/cache" "$root/fake-bin"
      ln -s "$cfg_dir" "$root/config/nvim"
      ln -s "$pack_dir" "$root/data/nvim/site/pack/hm"

      local path_env="${pkgs.coreutils}/bin"
      if [ "$mode" = "dev" ]; then
        # Place a fake rustup proxy earlier on PATH to verify rust-analyzer bypasses rustup.
        cat > "$root/fake-bin/rustup" <<'SH'
    #!/bin/sh
    exit 1
    SH
        chmod +x "$root/fake-bin/rustup"
        ln -s "$root/fake-bin/rustup" "$root/fake-bin/rust-analyzer"

        # Place a fake TS 5 tsc earlier on PATH to verify tsgo fallback still allows TS 7 LSP.
        cat > "$root/fake-bin/tsc" <<'SH'
    #!/bin/sh
    echo "Version 5.9.3"
    SH
        chmod +x "$root/fake-bin/tsc"
        path_env="$root/fake-bin:$path_env"
      fi

      # Phase 1: pure startup must emit zero stderr and zero v:errmsg.
      env -i \
        TMPDIR="$root" \
        HOME="$root/home" \
        USER="tester" \
        LANG="C.UTF-8" \
        TERM="$term_val" \
        XDG_CONFIG_HOME="$root/config" \
        XDG_DATA_HOME="$root/data" \
        XDG_STATE_HOME="$root/state" \
        XDG_CACHE_HOME="$root/cache" \
        PATH="$path_env" \
        "$nvim_bin" --headless -i NONE -n \
          -c 'if v:errmsg != "" | echoerr v:errmsg | cquit 1 | endif' \
          -c 'qa!' 2>"$root/startup-stderr.log"

      if [ -s "$root/startup-stderr.log" ]; then
        echo "Neovim startup ($mode, TERM=$term_val) emitted stderr:" >&2
        cat "$root/startup-stderr.log" >&2
        exit 1
      fi

      # Phase 2: functional assertions (plugins, Treesitter, LSPs, formatting).
      env -i \
        TMPDIR="$root" \
        HOME="$root/home" \
        USER="tester" \
        LANG="C.UTF-8" \
        TERM="$term_val" \
        XDG_CONFIG_HOME="$root/config" \
        XDG_DATA_HOME="$root/data" \
        XDG_STATE_HOME="$root/state" \
        XDG_CACHE_HOME="$root/cache" \
        PATH="$path_env" \
        "$nvim_bin" --headless -i NONE -n -S "$script_file"
    }

    cat > "$TMPDIR/check-dev.lua" <<'LUA'
    local function fail(msg)
      io.stderr:write("FAIL: " .. msg .. "\n")
      vim.cmd("cquit 1")
    end

    local function assert_eq(actual, expected, label)
      if actual ~= expected then
        fail(string.format("%s: expected %s, got %s", label, vim.inspect(expected), vim.inspect(actual)))
      end
    end

    local function assert_true(cond, label)
      if not cond then
        fail("expected truthy: " .. label)
      end
    end

    if vim.v.errmsg ~= "" then
      fail("startup v:errmsg: " .. vim.v.errmsg)
    end

    -- Core state & Neovim 0.13 options
    assert_eq(vim.g.mapleader, " ", "mapleader")
    assert_eq(vim.g.colors_name, "retrobox", "colors_name")
    assert_eq(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg, nil, "Normal transparent bg")
    assert_eq(vim.o.showmode, true, "showmode")
    assert_eq(vim.o.autoread, true, "autoread")
    assert_eq(vim.o.autocomplete, true, "autocomplete")
    assert_eq(vim.o.complete, "o", "complete")

    -- No Lazy or Mason left behind
    assert_true(not pcall(require, "lazy"), "lazy must not be loadable")
    assert_true(not pcall(require, "mason"), "mason must not be loadable")

    -- Optional nvim-web-devicons matches TERM=xterm-ghostty
    local has_devicons = pcall(require, "nvim-web-devicons")
    if vim.env.TERM == "xterm-ghostty" then
      assert_true(has_devicons, "nvim-web-devicons should load in ghostty")
    else
      assert_true(not has_devicons, "nvim-web-devicons should stay unloaded outside ghostty")
    end

    -- Built-in 0.13 opt packages loaded
    assert_eq(vim.fn.exists(":Cfilter"), 2, ":Cfilter command")
    assert_eq(vim.fn.exists(":Undotree"), 2, ":Undotree command")
    assert_eq(vim.fn.exists(":DiffTool"), 2, ":DiffTool command")

    -- All kept plugin modules load cleanly
    for _, mod in ipairs({
      "which-key",
      "oil",
      "telescope",
      "gitsigns",
      "mini.ai",
      "nvim-autopairs",
      "nvim-treesitter",
      "treesitter-context",
      "nvim-ts-autotag",
      "conform",
      "auto-session",
    }) do
      local ok, err = pcall(require, mod)
      assert_true(ok, "require('" .. mod .. "') failed: " .. tostring(err))
    end

    local telescope = require("telescope")
    assert_true(telescope.extensions.fzf ~= nil, "telescope fzf extension loaded")
    assert_true(telescope.extensions["ui-select"] ~= nil, "telescope ui-select extension loaded")

    -- Keymaps
    local function has_map(mode, lhs)
      return vim.fn.maparg(lhs, mode) ~= ""
    end
    assert_true(has_map("n", "<Space>sc"), "<leader>sc mapped")
    assert_true(not has_map("n", "<Space>sn"), "<leader>sn removed")
    assert_true(has_map("n", "<Space>ss"), "<leader>ss mapped")
    assert_true(has_map("n", "<Space>f"), "<leader>f mapped")
    assert_true(has_map("n", "<Space>e"), "<leader>e mapped")
    assert_true(has_map("n", "<C-n>"), "<C-n> mapped")
    assert_true(has_map("n", "<C-b>"), "<C-b> mapped")
    assert_true(not has_map("n", "s"), "s no longer mapped to Nop")

    -- Treesitter: all 31 configured grammars + inherited hcl have parser & highlight queries
    local langs = {
      "bash", "c", "css", "diff", "glsl", "go", "graphql", "groovy", "hcl",
      "html", "java", "javascript", "json", "kotlin", "lua", "luadoc",
      "markdown", "markdown_inline", "nix", "proto", "python", "query",
      "rust", "svelte", "terraform", "thrift", "toml", "tsx", "typescript",
      "vim", "vimdoc", "yaml",
    }
    for _, lang in ipairs(langs) do
      assert_true(pcall(vim.treesitter.language.add, lang), "ts parser: " .. lang)
      assert_true(vim.treesitter.query.get(lang, "highlights") ~= nil, "ts highlights: " .. lang)
    end

    -- Treesitter FileType behavior: supported buffer gets indentexpr, unsupported does not, >100 KiB stops highlighter
    vim.cmd("enew")
    vim.bo.filetype = "nix"
    assert_true(vim.bo.indentexpr:find("nvim%-treesitter") ~= nil, "nix sets treesitter indentexpr")

    vim.cmd("enew")
    vim.bo.filetype = "text"
    assert_true(vim.bo.indentexpr:find("nvim%-treesitter") == nil, "unsupported ft skips treesitter indentexpr")

    local big_notified = false
    local orig_notify = vim.notify
    vim.notify = function(msg, level, opts)
      if type(msg) == "string" and msg:find("larger than 100KB") then
        big_notified = true
        return
      end
      return orig_notify(msg, level, opts)
    end
    local big_file = vim.env.TMPDIR .. "/big.lua"
    local fh = assert(io.open(big_file, "w"))
    fh:write(string.rep("-- padding line for oversized lua buffer\n", 3000))
    fh:close()
    vim.cmd("edit " .. vim.fn.fnameescape(big_file))
    vim.notify = orig_notify
    assert_true(big_notified, "oversized lua emitted 100KB treesitter warning")
    assert_true(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] == nil, "oversized lua stops treesitter")

    -- Dev executables on PATH
    for _, bin in ipairs({
      "nixd", "nixfmt", "tsc", "tsgo", "oxlint", "tsgolint", "oxfmt",
      "gopls", "terraform-ls", "lua-language-server", "stylua",
      "ty", "ruff", "rg", "fd",
    }) do
      assert_eq(vim.fn.executable(bin), 1, "executable: " .. bin)
    end

    -- Enabled LSPs
    for _, srv in ipairs({
      "nixd", "tsc", "oxlint", "gopls", "terraformls", "lua_ls", "ty", "ruff", "rust_analyzer",
    }) do
      assert_true(vim.lsp.is_enabled(srv), "lsp enabled: " .. srv)
    end

    -- rust_analyzer bypassed fake rustup proxy and points at Nix store binary
    local ra_cmd = vim.lsp.config.rust_analyzer.cmd
    assert_true(type(ra_cmd) == "table" and type(ra_cmd[1]) == "string", "rust_analyzer cmd table")
    assert_true(vim.startswith(ra_cmd[1], "/nix/store/"), "rust_analyzer pinned to /nix/store, got: " .. tostring(ra_cmd[1]))

    -- Nuked and absent devShell LSPs stay disabled
    for _, srv in ipairs({
      "eslint", "jsonls", "taplo", "tombi", "golangci_lint_ls",
      "jdtls", "kotlin_language_server", "hls", "dartls",
      "clangd", "glsl_analyzer", "tailwindcss",
    }) do
      assert_true(not vim.lsp.is_enabled(srv), "lsp disabled when absent: " .. srv)
    end

    -- Real conform formatting check with stylua
    vim.cmd("enew")
    vim.bo.filetype = "lua"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local   x={1,2,3}" })
    local ok_fmt, fmt_err = require("conform").format({ async = false, lsp_format = "never" })
    assert_true(ok_fmt, "conform stylua format failed: " .. tostring(fmt_err))
    local formatted = vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]
    assert_eq(formatted, "local x = { 1, 2, 3 }", "stylua formatted line")

    -- Overlapping LspProgress tokens for the same client stay independent
    vim.api.nvim_exec_autocmds("LspProgress", {
      data = { client_id = 99, params = { token = "tok-a", value = { kind = "begin", title = "A", percentage = 10 } } },
    })
    vim.api.nvim_exec_autocmds("LspProgress", {
      data = { client_id = 99, params = { token = "tok-b", value = { kind = "begin", title = "B", percentage = 50 } } },
    })
    vim.api.nvim_exec_autocmds("LspProgress", {
      data = { client_id = 99, params = { token = "tok-a", value = { kind = "end", message = "done" } } },
    })
    assert_true(vim.ui.progress_status() ~= "", "ending token A must not clear active token B progress")
    vim.api.nvim_exec_autocmds("LspProgress", {
      data = { client_id = 99, params = { token = "tok-b", value = { kind = "end", message = "done" } } },
    })

    -- Real TypeScript 7 LSP attaches via tsgo fallback despite fake TS 5 tsc earlier on PATH
    local ts_dir = vim.env.TMPDIR .. "/ts-proj"
    vim.fn.mkdir(ts_dir, "p")
    local pkg_fh = assert(io.open(ts_dir .. "/package.json", "w"))
    pkg_fh:write('{"name":"smoke"}\n')
    pkg_fh:close()
    local ts_file = ts_dir .. "/index.ts"
    local ts_fh = assert(io.open(ts_file, "w"))
    ts_fh:write("export const x: number = 1;\n")
    ts_fh:close()
    vim.cmd("edit " .. vim.fn.fnameescape(ts_file))
    local ts_attached = vim.wait(10000, function()
      return #vim.lsp.get_clients({ bufnr = 0, name = "tsc" }) > 0
    end, 50)
    assert_true(ts_attached, "tsc (TS 7 via tsgo fallback) should attach despite TS 5 tsc on PATH")

    -- Native vim.snippet expansion and placeholder jumping
    vim.cmd("enew")
    vim.snippet.expand("call($1, $2)")
    assert_true(vim.snippet.active({ direction = 1 }), "snippet active after expand")
    vim.snippet.jump(1)
    assert_true(vim.snippet.active({ direction = -1 }), "snippet jumped to second placeholder")
    vim.snippet.stop()

    vim.cmd("qa!")
    LUA

    cat > "$TMPDIR/check-base.lua" <<'LUA'
    local function fail(msg)
      io.stderr:write("FAIL: " .. msg .. "\n")
      vim.cmd("cquit 1")
    end

    if vim.v.errmsg ~= "" then
      fail("base startup v:errmsg: " .. vim.v.errmsg)
    end
    if vim.g.colors_name ~= "retrobox" then
      fail("base colors_name expected retrobox, got: " .. tostring(vim.g.colors_name))
    end
    for _, srv in ipairs({ "nixd", "tsc", "oxlint", "gopls", "rust_analyzer", "ty", "ruff" }) do
      if vim.lsp.is_enabled(srv) then
        fail("base mode should not enable LSP: " .. srv)
      end
    end
    vim.cmd("qa!")
    LUA

    run_nvim_check "dev" "${devNvim}/bin/nvim" "${devConfigDir}" "${devPackDir}" "xterm-256color" "$TMPDIR/check-dev.lua"
    run_nvim_check "dev" "${devNvim}/bin/nvim" "${devConfigDir}" "${devPackDir}" "xterm-ghostty" "$TMPDIR/check-dev.lua"
    run_nvim_check "base" "${baseNvim}/bin/nvim" "${baseConfigDir}" "${basePackDir}" "xterm-256color" "$TMPDIR/check-base.lua"

    # Project devShell rust-analyzer on PATH takes precedence over vim.g.nix_rust_analyzer.
    ra_root="$TMPDIR/run-devshell-ra"
    mkdir -p "$ra_root/home" "$ra_root/config" "$ra_root/data/nvim/site/pack" "$ra_root/state" "$ra_root/cache" "$ra_root/proj-bin"
    ln -s "${devConfigDir}" "$ra_root/config/nvim"
    ln -s "${devPackDir}" "$ra_root/data/nvim/site/pack/hm"
    printf '#!/bin/sh\nexit 0\n' > "$ra_root/proj-bin/rust-analyzer"
    chmod +x "$ra_root/proj-bin/rust-analyzer"
    env -i \
      TMPDIR="$ra_root" \
      HOME="$ra_root/home" \
      USER="tester" \
      LANG="C.UTF-8" \
      TERM="xterm-256color" \
      XDG_CONFIG_HOME="$ra_root/config" \
      XDG_DATA_HOME="$ra_root/data" \
      XDG_STATE_HOME="$ra_root/state" \
      XDG_CACHE_HOME="$ra_root/cache" \
      PATH="$ra_root/proj-bin:${pkgs.coreutils}/bin" \
      "${devNvim}/bin/nvim" --headless -i NONE -n \
        -c 'lua local cmd = vim.lsp.config.rust_analyzer.cmd; if not (type(cmd) == "table" and cmd[1] == vim.env.TMPDIR .. "/proj-bin/rust-analyzer") then io.stderr:write("FAIL: devshell rust-analyzer not preferred, got: " .. vim.inspect(cmd) .. "\n"); vim.cmd("cquit 1") end' \
        -c 'qa!'

    touch "$out"
  ''
