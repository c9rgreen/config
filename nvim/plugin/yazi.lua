-- yazi: browse and manage files with Yazi in a floating window
-- (implementation in lua/yazi/)
if vim.g.loaded_yazi then
   return
end
vim.g.loaded_yazi = true

vim.api.nvim_create_user_command('Yazi', function(cmd)
   local path = cmd.args ~= '' and vim.fn.expand(cmd.args) or nil
   require('yazi').open({ path = path })
end, {
   nargs = '?',
   complete = 'file',
   desc = 'Open Yazi (in a directory, or with a file hovered; default: resume)',
})

vim.keymap.set('n', '<leader>e', function() require('yazi').open() end, { desc = 'Yazi' })
vim.keymap.set('n', '<leader>E', function()
   require('yazi').open({ path = vim.api.nvim_buf_get_name(0) })
end, { desc = 'Yazi at current file' })
