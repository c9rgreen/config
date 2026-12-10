-- tektite.nvim: an Obsidian-vault workspace for Neovim (lua/tektite/).
if vim.g.loaded_tektite then
   return
end
vim.g.loaded_tektite = true

vim.api.nvim_create_user_command('Tektite', function(cmd)
   require('tektite').command(cmd)
end, {
   nargs = '*',
   complete = function(arg_lead, line)
      return require('tektite').complete(arg_lead, line)
   end,
   desc = 'Open the tektite workspace for a vault, or run a tektite action',
})

-- `nvim obsidian://open?vault=Notes&file=Ideas` opens the note.
vim.api.nvim_create_autocmd('BufReadCmd', {
   group = vim.api.nvim_create_augroup('tektite.uri', { clear = true }),
   pattern = 'obsidian://*',
   callback = function(ev)
      local uri = ev.match
      vim.schedule(function()
         if vim.api.nvim_buf_is_valid(ev.buf) then
            pcall(vim.api.nvim_buf_delete, ev.buf, { force = true })
         end
         require('tektite').setup_if_needed()
         require('tektite.ops').handle_uri(uri)
      end)
   end,
})
