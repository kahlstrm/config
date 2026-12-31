-- Native Neovim 0.13 completion & vim.snippet keymaps.
local npairs = require 'nvim-autopairs'

-- <CR>: confirm selected completion item (or first item when none selected), else autopairs <CR>.
vim.keymap.set('i', '<CR>', function()
  if vim.fn.pumvisible() == 1 then
    if vim.fn.complete_info({ 'selected' }).selected ~= -1 then
      return npairs.esc '<C-y>'
    end
    return npairs.esc '<C-n><C-y>'
  end
  return npairs.autopairs_cr()
end, { expr = true, replace_keycodes = false, desc = 'Confirm completion or newline' })

-- <Tab>/<S-Tab>: cycle completion menu, then jump snippet placeholders, else literal key.
vim.keymap.set({ 'i', 's' }, '<Tab>', function()
  if vim.fn.pumvisible() == 1 then
    return '<C-n>'
  end
  if vim.snippet.active { direction = 1 } then
    return '<cmd>lua vim.snippet.jump(1)<cr>'
  end
  return '<Tab>'
end, { expr = true, desc = 'Next completion or snippet jump' })

vim.keymap.set({ 'i', 's' }, '<S-Tab>', function()
  if vim.fn.pumvisible() == 1 then
    return '<C-p>'
  end
  if vim.snippet.active { direction = -1 } then
    return '<cmd>lua vim.snippet.jump(-1)<cr>'
  end
  return '<S-Tab>'
end, { expr = true, desc = 'Previous completion or snippet jump' })

-- <C-l>/<C-h>: snippet navigation matching prior LuaSnip bindings.
vim.keymap.set({ 'i', 's' }, '<C-l>', function()
  if vim.snippet.active { direction = 1 } then
    vim.snippet.jump(1)
  end
end, { desc = 'Jump to next snippet placeholder' })

vim.keymap.set({ 'i', 's' }, '<C-h>', function()
  if vim.snippet.active { direction = -1 } then
    vim.snippet.jump(-1)
  end
end, { desc = 'Jump to previous snippet placeholder' })

-- Manual LSP completion trigger.
vim.keymap.set('i', '<C-Space>', function()
  vim.lsp.completion.get()
end, { desc = 'Trigger LSP completion' })
