-- Set <space> as the leader key before plugin setup and keymaps.
vim.g.mapleader = ' '
vim.g.maplocalleader = ' '

-- Enable Nerd Font icons only in Ghostty.
vim.g.have_nerd_font = os.getenv 'TERM' == 'xterm-ghostty'
if vim.g.have_nerd_font then
  vim.cmd.packadd 'nvim-web-devicons'
end

-- Built-in Neovim 0.13 opt-in packages.
vim.cmd.packadd 'cfilter'
vim.cmd.packadd 'nvim.undotree'
vim.cmd.packadd 'nvim.difftool'

-- [[ Options ]]
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.mouse = ''
vim.opt.showmode = true
vim.opt.autoread = true
vim.opt.breakindent = true
vim.opt.undofile = true
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.signcolumn = 'yes'
vim.opt.updatetime = 250
vim.opt.timeoutlen = 300
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.opt.list = true
vim.opt.listchars = { tab = '» ', trail = '·', nbsp = '␣' }
vim.opt.winborder = 'rounded'
vim.opt.tabstop = 4
vim.opt.softtabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.inccommand = 'split'
vim.opt.cursorline = true
vim.opt.scrolloff = 10
vim.opt.rulerformat = '%2l:%-2v'
vim.opt.title = true
vim.opt.titlestring = 'nvim %{fnamemodify(getcwd(),":t")}'

-- Native Neovim 0.13 completion defaults (LSP omnifunc only so prose doesn't hijack <CR>).
vim.opt.completeopt = { 'menu', 'menuone', 'noselect', 'fuzzy', 'popup' }
vim.opt.complete = 'o'
vim.opt.autocomplete = true

-- Diagnostics
vim.diagnostic.config { virtual_text = true }

-- [[ Basic Keymaps ]]
vim.keymap.set('n', '<leader>e', '<CMD>Oil<CR>', { desc = 'Open parent directory' })
vim.keymap.set('n', '<leader>E', '<CMD>Oil .<CR>', { desc = 'Open root directory' })

-- Tab and Shift+Tab move between buffers
vim.keymap.set('n', '<tab>', '<cmd>bnext<cr>', { desc = 'Next Buffer' })
vim.keymap.set('n', '<S-tab>', '<cmd>bprev<cr>', { desc = 'Previous Buffer' })
-- Separate <C-i> from <Tab>
vim.keymap.set('n', '<C-i>', '<C-i>', { silent = true, desc = 'Jump list forward' })

-- Clear search highlights on <Esc>
vim.keymap.set('n', '<esc>', '<cmd>nohlsearch<cr>')

-- Diagnostic keymaps
vim.keymap.set('n', '<leader>xq', vim.diagnostic.setloclist, { desc = 'Open diagnostic [q]uickfix list (buffer)' })
vim.keymap.set('n', '<leader>q', vim.diagnostic.setqflist, { desc = 'Open diagnostic [q]uickfix list (workspace)' })

local function jump_diagnostic(count)
  vim.diagnostic.jump {
    count = count,
    on_jump = function(diagnostic, bufnr)
      if diagnostic then
        vim.diagnostic.open_float { buf = bufnr, scope = 'cursor', focus = false }
      end
    end,
  }
end

vim.keymap.set('n', '<c-n>', function()
  jump_diagnostic(1)
end, { desc = 'Next diagnostic' })
vim.keymap.set('n', '<c-b>', function()
  jump_diagnostic(-1)
end, { desc = 'Previous diagnostic' })

-- Exit terminal mode
vim.keymap.set('t', '<Esc><Esc>', '<C-\\><C-n>', { desc = 'Exit terminal mode' })

-- Disable arrow keys in normal mode
vim.keymap.set('n', '<left>', '<cmd>echo "Use h to move!!"<CR>')
vim.keymap.set('n', '<right>', '<cmd>echo "Use l to move!!"<CR>')
vim.keymap.set('n', '<up>', '<cmd>echo "Use k to move!!"<CR>')
vim.keymap.set('n', '<down>', '<cmd>echo "Use j to move!!"<CR>')

-- Split navigation
vim.keymap.set('n', '<C-h>', '<C-w><C-h>', { desc = 'Move focus to the left window' })
vim.keymap.set('n', '<C-l>', '<C-w><C-l>', { desc = 'Move focus to the right window' })
vim.keymap.set('n', '<C-j>', '<C-w><C-j>', { desc = 'Move focus to the lower window' })
vim.keymap.set('n', '<C-k>', '<C-w><C-k>', { desc = 'Move focus to the upper window' })

-- [[ Basic Autocommands ]]
vim.api.nvim_create_autocmd('TextYankPost', {
  desc = 'Highlight when yanking (copying) text',
  group = vim.api.nvim_create_augroup('kickstart-highlight-yank', { clear = true }),
  callback = function()
    vim.hl.hl_op()
  end,
})

-- Write Without Formatting (skip BufWritePre autocmds)
vim.api.nvim_create_user_command('WWF', 'noautocmd write', { desc = 'Write without formatting' })

-- [[ Plugin Setup ]]
require 'kahlstrm.plugins.themes'
require 'kahlstrm.plugins.which-key'
require 'kahlstrm.plugins.oil'
require 'kahlstrm.plugins.telescope'
require 'kahlstrm.plugins.git'
require('mini.ai').setup { n_lines = 500 }
require 'kahlstrm.plugins.treesitter'
require 'kahlstrm.plugins.autopairs'
require 'kahlstrm.plugins.completion'
require 'kahlstrm.plugins.lsp'
require 'kahlstrm.plugins.formatter'
require 'kahlstrm.plugins.auto-session'

-- vim: ts=2 sts=2 sw=2 et
