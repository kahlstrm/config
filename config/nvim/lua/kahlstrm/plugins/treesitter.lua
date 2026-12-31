-- Grammars and queries are provided by Nix via nvim-treesitter.withPlugins.
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('kahlstrm-treesitter', { clear = true }),
  callback = function(args)
    local max_filesize = 100 * 1024 -- 100 KiB
    local name = vim.api.nvim_buf_get_name(args.buf)
    if name ~= '' then
      local ok, stats = pcall(vim.uv.fs_stat, name)
      if ok and stats and stats.size > max_filesize then
        pcall(vim.treesitter.stop, args.buf)
        vim.notify('File larger than 100KB; treesitter disabled for performance', vim.log.levels.WARN, { title = 'Treesitter' })
        return
      end
    end

    if pcall(vim.treesitter.start, args.buf) then
      local lang = vim.treesitter.language.get_lang(vim.bo[args.buf].filetype)
      if lang and vim.treesitter.query.get(lang, 'indents') ~= nil then
        vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
      end
    end
  end,
})

require('treesitter-context').setup {
  multiline_threshold = 1,
  max_lines = 5,
  trim_scope = 'inner',
  on_attach = function()
    vim.cmd 'hi TreesitterContextBottom gui=underline guisp=Grey'
  end,
}

require('nvim-ts-autotag').setup {}
