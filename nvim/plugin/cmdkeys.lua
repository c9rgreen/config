-- cmdkeys: macOS-style Command-key mappings (the code is in lua/cmdkeys/)
if vim.g.loaded_cmdkeys then
   return
end
vim.g.loaded_cmdkeys = true

-- doc/tags is ignored by git, so build it on a fresh checkout.
local doc = vim.fn.stdpath('config') .. '/doc'
if not vim.uv.fs_stat(doc .. '/tags') then
   vim.cmd.helptags(vim.fn.fnameescape(doc))
end

require('cmdkeys').setup()
