local conform = require 'conform'

conform.setup {
  formatters_by_ft = {
    lua = { 'stylua' },
    yml = { 'oxfmt' },
    yaml = { 'oxfmt' },
    json = { 'oxfmt' },
    jsonc = { 'oxfmt' },
    javascript = { 'oxfmt' },
    typescript = { 'oxfmt' },
    javascriptreact = { 'oxfmt' },
    typescriptreact = { 'oxfmt' },
    svelte = { 'oxfmt' },
    css = { 'oxfmt' },
    html = { 'oxfmt' },
    markdown = { 'oxfmt' },
    graphql = { 'oxfmt' },
  },
}

local disable_lsp_format_filetypes = { c = true, cpp = true }

-- Single BufWritePre handler guarantees oxlint fixes land BEFORE conform formats.
vim.api.nvim_create_autocmd('BufWritePre', {
  group = vim.api.nvim_create_augroup('kahlstrm-format-on-save', { clear = true }),
  callback = function(args)
    for _, client in ipairs(vim.lsp.get_clients { bufnr = args.buf, name = 'oxlint' }) do
      local result = client:request_sync('workspace/executeCommand', {
        command = 'oxc.fixAll',
        arguments = { { uri = vim.uri.from_buf(args.buf) } },
      }, 1000, args.buf)
      if result and result.err then
        vim.notify('oxlint fixAll failed: ' .. tostring(result.err.message or result.err), vim.log.levels.WARN)
      end
    end

    local lsp_format_opt = disable_lsp_format_filetypes[vim.bo[args.buf].filetype] and 'never' or 'fallback'
    conform.format {
      bufnr = args.buf,
      timeout_ms = 500,
      lsp_format = lsp_format_opt,
    }
  end,
})

vim.keymap.set('', '<leader>f', function()
  conform.format { async = true, lsp_format = 'fallback' }
end, { desc = '[F]ormat buffer' })
