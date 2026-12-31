-- <CR> is wired in completion.lua so popup confirmation and autopairs cooperate.
require('nvim-autopairs').setup {
  map_cr = false,
}
