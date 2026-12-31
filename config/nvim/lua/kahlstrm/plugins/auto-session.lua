require('auto-session').setup {
  suppressed_dirs = { '~/', '~/Projects', '~/Downloads', '/' },
  use_git_branch = true,
  git_auto_restore_on_branch_change = true,
}

vim.keymap.set('n', '<leader>ss', '<cmd>AutoSession search<CR>', { desc = '[S]earch [S]essions' })
