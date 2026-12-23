-- tumbleweed.nvim: Taskwarrior and Timewarrior in Neovim (lua/tumbleweed/).
if vim.g.loaded_tumbleweed then
   return
end
vim.g.loaded_tumbleweed = true

vim.api.nvim_create_user_command('Task', function(cmd)
   require('tumbleweed.task').command(cmd.args, cmd.smods)
end, {
   nargs = '*',
   complete = function(...) return require('tumbleweed.task').complete(...) end,
   desc = 'Taskwarrior report ([report] [filter]), or add <task>',
})

vim.api.nvim_create_user_command('Timew', function(cmd)
   require('tumbleweed.time').command(cmd.args, cmd.smods)
end, {
   nargs = '*',
   complete = function(...) return require('tumbleweed.time').complete(...) end,
   desc = 'Timewarrior intervals ([range] [tags]), or start/stop/continue/cancel/track/undo/chart',
})

require('tumbleweed').highlights()
vim.api.nvim_create_autocmd('ColorScheme', {
   group = vim.api.nvim_create_augroup('tumbleweed.highlights', { clear = true }),
   callback = function() require('tumbleweed').highlights() end,
})

require('tumbleweed.task').auto_sync()
