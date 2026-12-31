local telescope = require 'telescope'
local actions = require 'telescope.actions'
local builtin = require 'telescope.builtin'
local themes = require 'telescope.themes'

telescope.setup {
  defaults = {
    mappings = {
      n = {
        ['<S-d>'] = actions.delete_buffer,
      },
    },
    file_ignore_patterns = { '^.git/', '^node_modules/' },
    path_display = { 'truncate' },
  },
  extensions = {
    ['ui-select'] = {
      themes.get_dropdown(),
    },
  },
}

telescope.load_extension 'fzf'
telescope.load_extension 'ui-select'

vim.keymap.set('n', '<leader>sh', builtin.help_tags, { desc = '[S]earch [H]elp' })
vim.keymap.set('n', '<leader>sk', builtin.keymaps, { desc = '[S]earch [K]eymaps' })
vim.keymap.set('n', '<leader>sf', function()
  builtin.find_files { hidden = true }
end, { desc = '[S]earch [F]iles' })
vim.keymap.set('n', '<leader>sw', builtin.grep_string, { desc = '[S]earch current [W]ord' })
vim.keymap.set('n', '<leader>sg', function()
  builtin.live_grep {
    additional_args = { '--hidden' },
  }
end, { desc = '[S]earch by [G]rep' })
vim.keymap.set('v', '<leader>sg', function()
  builtin.grep_string {
    additional_args = { '--hidden' },
  }
end, { desc = '[S]earch by [G]rep' })
vim.keymap.set('n', '<leader>sd', builtin.diagnostics, { desc = '[S]earch [D]iagnostics' })
vim.keymap.set('n', '<leader>sr', builtin.resume, { desc = '[S]earch [R]esume' })
vim.keymap.set('n', '<leader>s.', builtin.oldfiles, { desc = '[S]earch Recent Files ("." for repeat)' })
vim.keymap.set('n', '<leader><leader>', function()
  builtin.buffers { sort_mru = true }
end, { desc = '[ ] Find existing buffers' })

vim.keymap.set('n', '<leader>/', function()
  builtin.current_buffer_fuzzy_find(themes.get_dropdown {
    winblend = 10,
    previewer = false,
  })
end, { desc = '[/] Fuzzily search in current buffer' })

vim.keymap.set('n', '<leader>s/', function()
  builtin.live_grep {
    grep_open_files = true,
    prompt_title = 'Live Grep in Open Files',
  }
end, { desc = '[S]earch [/] in Open Files' })

vim.keymap.set('n', '<leader>sc', function()
  local config_repo = vim.env.FLAKE or vim.fn.expand '~/config'
  if vim.fn.isdirectory(config_repo) ~= 1 then
    vim.notify('Config repo not found at ' .. config_repo, vim.log.levels.WARN)
    return
  end
  builtin.find_files { cwd = config_repo }
end, { desc = '[S]earch [C]onfiguration files' })
