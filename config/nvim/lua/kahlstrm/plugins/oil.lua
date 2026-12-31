require('oil').setup {
  keymaps = {
    ['cd'] = { 'actions.cd', mode = 'n' },
    ['<leader>e'] = { 'actions.close', mode = 'n' },
    ['<C-h>'] = false,
    ['<C-l>'] = false,
    ['<C-r>'] = 'actions.refresh',
  },
  lsp_file_methods = {
    autosave_changes = 'unmodified',
  },
  view_options = {
    show_hidden = true,
  },
}
