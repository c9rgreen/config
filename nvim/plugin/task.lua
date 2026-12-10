-- task: Taskwarrior reports, a detail float and a picker (implementation in
-- lua/task/)
if vim.g.loaded_task then
   return
end
vim.g.loaded_task = true

vim.api.nvim_create_user_command('Task', function(cmd)
   require('task').command(cmd.args, cmd.smods)
end, {
   nargs = '*',
   complete = function(...) return require('task').complete(...) end,
   desc = 'Taskwarrior report ([report] [filter]), or add <task>',
})

vim.api.nvim_create_user_command('TaskPrint', function(cmd)
   require('task').command('print ' .. cmd.args, cmd.smods)
end, {
   nargs = '*',
   complete = function(lead, line, pos)
      local rest = line:gsub('^%S+', '', 1)
      return require('task').complete(lead, 'Task print' .. rest, pos - #line + #'Task print' + #rest)
   end,
   desc = 'Print a Taskwarrior report as a PDF ([report] [filter])',
})

require('task').highlights()
vim.api.nvim_create_autocmd('ColorScheme', {
   group = vim.api.nvim_create_augroup('task.highlights', { clear = true }),
   callback = function() require('task').highlights() end,
})

require('task').auto_sync()

vim.keymap.set('n', '<leader>t', function()
   require('task').command('', { tab = vim.fn.tabpagenr() })
end, { desc = 'Task report in a new tab' })
vim.keymap.set('n', '<leader>j', function()
   local task = require('task')
   require('task.view').panel(task.config.report, '', task.config.panel_height)
end, { desc = 'Toggle the task panel' })
vim.keymap.set('n', '<leader>P', function() require('task').command('print', {}) end, { desc = 'Print tasks' })
vim.keymap.set('n', '<leader>T', function() require('task.pick').open() end, { desc = 'Task picker' })
