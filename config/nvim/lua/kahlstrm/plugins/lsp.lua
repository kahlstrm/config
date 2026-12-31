-- Bridge LSP progress to Neovim 0.13 statusline (vim.ui.progress_status) and Ghostty OSC 9;4 bar.
vim.api.nvim_create_autocmd('LspProgress', {
  group = vim.api.nvim_create_augroup('kahlstrm-lsp-progress', { clear = true }),
  callback = function(ev)
    local value = ev.data.params.value
    vim.api.nvim_echo({ { value.message or 'done' } }, false, {
      id = 'lsp.' .. ev.data.client_id .. '.' .. tostring(ev.data.params.token),
      kind = 'progress',
      source = 'vim.lsp',
      title = value.title,
      status = value.kind ~= 'end' and 'running' or 'success',
      percent = value.percentage,
    })
  end,
})

local highlight_augroup = vim.api.nvim_create_augroup('kickstart-lsp-highlight', { clear = true })
local detach_augroup = vim.api.nvim_create_augroup('kickstart-lsp-detach', { clear = true })
local underline_disabled_langservers = { lua_ls = true }

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('kickstart-lsp-attach', { clear = true }),
  callback = function(event)
    local map = function(keys, func, desc, mode)
      mode = mode or 'n'
      vim.keymap.set(mode, keys, func, { buf = event.buf, desc = 'LSP: ' .. desc })
    end

    local builtin = require 'telescope.builtin'
    map('gd', builtin.lsp_definitions, '[G]oto [D]efinition')
    map('gr', builtin.lsp_references, '[G]oto [R]eferences')
    map('gI', builtin.lsp_implementations, '[G]oto [I]mplementation')
    map('<leader>D', builtin.lsp_type_definitions, 'Type [D]efinition')
    map('<leader>ds', builtin.lsp_document_symbols, '[D]ocument [S]ymbols')
    map('<leader>ws', builtin.lsp_dynamic_workspace_symbols, '[W]orkspace [S]ymbols')
    map('<leader>rn', vim.lsp.buf.rename, '[R]e[n]ame')
    map('<leader>ca', vim.lsp.buf.code_action, '[C]ode [A]ction', { 'n', 'x' })
    map('<C-Space>', function()
      vim.lsp.buf.code_action {
        filter = function(x)
          return type(x.kind) ~= 'string' or not vim.startswith(x.kind, 'refactor')
        end,
      }
    end, 'Code Action', { 'n', 'x' })
    map('gD', vim.lsp.buf.declaration, '[G]oto [D]eclaration')
    map('<C-s>', vim.lsp.buf.signature_help, 'Show function signature', { 'n', 'x', 'i' })

    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if not client then
      return
    end

    -- Enable native Neovim 0.13 LSP completion (autotrigger registers isIncomplete re-queries).
    if client:supports_method(vim.lsp.protocol.Methods.textDocument_completion) then
      vim.lsp.completion.enable(true, client.id, event.buf, { autotrigger = true })
    end

    if client:supports_method(vim.lsp.protocol.Methods.textDocument_documentHighlight) then
      vim.api.nvim_clear_autocmds { group = highlight_augroup, buf = event.buf }
      vim.api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' }, {
        buf = event.buf,
        group = highlight_augroup,
        callback = vim.lsp.buf.document_highlight,
      })
      vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
        buf = event.buf,
        group = highlight_augroup,
        callback = vim.lsp.buf.clear_references,
      })

      if not underline_disabled_langservers[client.name] then
        vim.api.nvim_set_hl(0, '@underline', { underline = true })
        vim.api.nvim_create_autocmd('LspTokenUpdate', {
          buf = event.buf,
          group = highlight_augroup,
          callback = function(args)
            local token_client = vim.lsp.get_client_by_id(args.data.client_id)
            if not token_client or underline_disabled_langservers[token_client.name] then
              return
            end
            local token = args.data.token
            local should_underline
            if token_client.name == 'rust_analyzer' then
              should_underline = token.modifiers.mutable
            else
              should_underline = token.type == 'variable' and not token.modifiers.readonly and not token.modifiers.defaultLibrary
            end
            if should_underline then
              vim.lsp.semantic_tokens.highlight_token(token, args.buf, args.data.client_id, '@underline')
            end
          end,
        })
      end

      vim.api.nvim_clear_autocmds { group = detach_augroup, buf = event.buf }
      vim.api.nvim_create_autocmd('LspDetach', {
        buf = event.buf,
        group = detach_augroup,
        callback = function(event2)
          local remaining = vim.lsp.get_clients { bufnr = event2.buf }
          for _, other in ipairs(remaining) do
            if other.id ~= event2.data.client_id and other:supports_method(vim.lsp.protocol.Methods.textDocument_documentHighlight) then
              return
            end
          end
          vim.lsp.buf.clear_references()
          vim.api.nvim_clear_autocmds { group = highlight_augroup, buf = event2.buf }
        end,
      })
    end

    if client:supports_method(vim.lsp.protocol.Methods.textDocument_inlayHint) then
      map('<leader>th', function()
        local enabled = vim.lsp.inlay_hint.is_enabled { bufnr = event.buf }
        vim.lsp.inlay_hint.enable(not enabled, { bufnr = event.buf })
      end, '[T]oggle Inlay [H]ints')
      vim.lsp.inlay_hint.enable(true, { bufnr = event.buf })
    end
  end,
})

local function has_bin(bin)
  return vim.fn.executable(bin) == 1
end

-- Respect a real rust-analyzer on PATH (e.g. project devShell), but bypass rustup's proxy
-- in favor of the Nix-packaged binary provided via vim.g.nix_rust_analyzer.
local function resolve_rust_analyzer()
  local on_path = vim.fn.exepath 'rust-analyzer'
  if on_path ~= '' then
    local real = vim.uv.fs_realpath(on_path) or on_path
    if vim.fs.basename(real) ~= 'rustup' then
      return on_path
    end
  end
  if type(vim.g.nix_rust_analyzer) == 'string' and has_bin(vim.g.nix_rust_analyzer) then
    return vim.g.nix_rust_analyzer
  end
  return nil
end

local function enable_server(name, config)
  if config and next(config) ~= nil then
    local base = vim.lsp.config[name]
    local base_on_attach = base and base.on_attach
    local custom_on_attach = config.on_attach
    if base_on_attach and custom_on_attach then
      config.on_attach = function(client, bufnr)
        base_on_attach(client, bufnr)
        custom_on_attach(client, bufnr)
      end
    end
    vim.lsp.config(name, config)
  end
  vim.lsp.enable(name)
end

-- Core dev servers (active when their binary is present via Nix extraPackages or a project devShell).
local servers = {
  nixd = {
    bin = 'nixd',
    config = {
      settings = {
        nixd = {
          formatting = {
            command = { 'nixfmt' },
          },
        },
      },
    },
  },
  gopls = { bin = 'gopls' },
  ty = { bin = 'ty' },
  ruff = { bin = 'ruff' },
  oxlint = { bin = 'oxlint' },
  terraformls = {
    bin = 'terraform-ls',
    config = {
      cmd = { 'terraform-ls', 'serve', '-log-file', '/dev/null' },
    },
  },
  lua_ls = {
    bin = 'lua-language-server',
    config = {
      settings = {
        Lua = {
          completion = {
            callSnippet = 'Replace',
          },
        },
      },
    },
  },

  -- Optional / mac-work / project devShell servers (silent unless binary is on PATH).
  jdtls = { bin = 'jdtls' },
  kotlin_language_server = { bin = 'kotlin-language-server' },
  tailwindcss = {
    bin = 'tailwindcss-language-server',
    config = {
      settings = {
        tailwindCSS = {
          experimental = {
            classRegex = {
              { 'cva\\(([^)]*)\\)', '["\'`]([^"\'`]*).*?["\'`]' },
              { 'cx\\(([^)]*)\\)', "(?:'|\"|`)([^']*)(?:'|\"|`)" },
              { 'cn\\(([^)]*)\\)', '["\'`]([^"\'`]*).*?["\'`]' },
            },
          },
        },
      },
    },
  },
  clangd = { bin = 'clangd' },
  glsl_analyzer = { bin = 'glsl_analyzer' },
  hls = { bin = 'haskell-language-server-wrapper' },
  dartls = { bin = 'dart' },
}

for server_name, entry in pairs(servers) do
  if has_bin(entry.bin) then
    enable_server(server_name, entry.config)
  end
end

if has_bin 'tsc' or has_bin 'tsgo' then
  enable_server 'tsc'
end

local rust_analyzer_bin = resolve_rust_analyzer()
if rust_analyzer_bin then
  enable_server('rust_analyzer', {
    cmd = { rust_analyzer_bin },
  })
end
