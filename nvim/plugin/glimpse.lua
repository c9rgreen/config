-- glimpse: inline images and diagrams (implementation in lua/glimpse/)
if vim.g.loaded_glimpse then
   return
end
vim.g.loaded_glimpse = true

require('glimpse').setup()
