-- tumbleweed (Taskwarrior and Timewarrior: reports, capture, intervals, ...;
-- :Task and :Timew). Kept in this config under pack/local/opt instead of
-- fetched by vim.pack.
vim.cmd.packadd('tumbleweed.nvim')

-- doc/tags is ignored by git, so build it on a fresh checkout.
local doc = vim.fn.stdpath('config') .. '/pack/local/opt/tumbleweed.nvim/doc'
if not vim.uv.fs_stat(doc .. '/tags') then
   vim.cmd.helptags(vim.fn.fnameescape(doc))
end

-- The defaults (lua/tumbleweed/init.lua) are what this config uses; pass
-- { task = {...}, time = {...} } to require('tumbleweed').setup() to change
-- them.

local function map(lhs, fn, desc)
   vim.keymap.set('n', lhs, fn, { desc = desc })
end

map('<leader>a', function() require('tumbleweed.task.capture').open() end, 'Add tasks')
map('<leader>t', function()
   require('tumbleweed.task').command('', { tab = vim.fn.tabpagenr() })
end, 'Task report in a new tab')
map('<leader>j', function()
   local config = require('tumbleweed').config.task
   require('tumbleweed.task.view').panel(config.report, '', config.panel_height)
end, 'Toggle the task panel')
map('<leader>P', function() require('tumbleweed.task').command('print', {}) end, 'Print tasks')
map('<leader>T', function() require('tumbleweed.task.pick').open() end, 'Task picker')
map('<leader>w', function() require('tumbleweed.time').command('', {}) end, 'Timewarrior intervals')
map('<leader>W', function() require('tumbleweed.time.pick').open() end, 'Timewarrior picker')
