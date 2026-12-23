-- lazygit: git UI in a floating window that opens files and diffs in this
-- Neovim (implementation in lua/lazygit/)
if vim.g.loaded_lazygit then
   return
end
vim.g.loaded_lazygit = true

vim.api.nvim_create_user_command('Lazygit', function(cmd)
   local lazygit = require('lazygit')
   if cmd.args == '' then
      lazygit.toggle()
   elseif cmd.args == 'history' then
      if cmd.range > 0 then
         lazygit.history(cmd.line1, cmd.line2)
      else
         lazygit.history()
      end
   elseif cmd.args == 'blame' then
      lazygit.blame(cmd.range > 0 and cmd.line2 or nil)
   else
      vim.notify('Lazygit: unknown argument: ' .. cmd.args, vim.log.levels.ERROR)
   end
end, {
   nargs = '?',
   range = true,
   complete = function(lead)
      return vim.tbl_filter(function(s) return vim.startswith(s, lead) end, { 'blame', 'history' })
   end,
   desc = 'Lazygit, or the history of this file (or range) or blame of this line in it',
})

vim.keymap.set('n', '<leader>gl', function() require('lazygit').toggle() end, { desc = 'Lazygit' })
vim.keymap.set('n', '<leader>gf', function() require('lazygit').history() end, { desc = 'File history (lazygit)' })
vim.keymap.set('x', '<leader>gf', function()
   local first, last = vim.fn.line('v'), vim.fn.line('.')
   vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
   require('lazygit').history(first, last)
end, { desc = 'Line history (lazygit)' })
vim.keymap.set('n', '<leader>gb', function() require('lazygit').blame() end, { desc = 'Blame line (lazygit)' })
