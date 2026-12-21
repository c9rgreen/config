-- tektite (Obsidian-vault workspace: explorer, backlinks, graph, ...; :Tektite).
-- Kept in this config under pack/local/opt instead of fetched by vim.pack.
vim.cmd.packadd('tektite.nvim')

-- doc/tags is ignored by git, so build it on a fresh checkout.
local doc = vim.fn.stdpath('config') .. '/pack/local/opt/tektite.nvim/doc'
if not vim.uv.fs_stat(doc .. '/tags') then
   vim.cmd.helptags(vim.fn.fnameescape(doc))
end

-- Icons come from mini.icons, set up in plugins/mini.lua (loaded first).
require('tektite').setup({
   vault = '~/PKM', -- :Tektite with no argument outside a vault
   icons = true,
   powerline = true, -- window bars in the statusline's powerline style
})

-- Today's daily note from anywhere; opens the PKM workspace if needed.
vim.keymap.set('n', '<leader>nd', '<Cmd>Tektite daily<CR>', { desc = "Today's daily note" })
