-- Built-in retrobox (gruvbox8-derived) with transparent backgrounds.
vim.o.background = 'dark'

local transparent_groups = {
  'Normal',
  'NormalNC',
  'NormalFloat',
  'FloatBorder',
  'SignColumn',
  'FoldColumn',
  'WinSeparator',
  'EndOfBuffer',
}

local function apply_transparency()
  for _, group in ipairs(transparent_groups) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = group, link = false })
    if ok then
      hl.bg = nil
      hl.ctermbg = nil
      vim.api.nvim_set_hl(0, group, hl)
    end
  end
end

vim.api.nvim_create_autocmd('ColorScheme', {
  group = vim.api.nvim_create_augroup('kahlstrm-transparent-bg', { clear = true }),
  pattern = 'retrobox',
  callback = apply_transparency,
})

vim.cmd.colorscheme 'retrobox'
