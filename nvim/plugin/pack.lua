-- pack: Ex commands for the native plugin manager (vim.pack)
if vim.g.loaded_pack then
   return
end
vim.g.loaded_pack = true

local function pack_complete(arg_lead)
   local names = vim.tbl_map(
      function(p) return p.spec.name end,
      vim.pack.get(nil, { info = false })
   )
   return vim.tbl_filter(function(name) return vim.startswith(name, arg_lead) end, names)
end

vim.api.nvim_create_user_command('PackUpdate', function(cmd)
   vim.pack.update(#cmd.fargs > 0 and cmd.fargs or nil, { force = cmd.bang })
end, {
   nargs = '*',
   bang = true,
   complete = pack_complete,
   desc = 'Update plugins (all if no names; ! applies without confirmation)',
})

vim.api.nvim_create_user_command('PackDel', function(cmd)
   vim.pack.del(cmd.fargs, { force = cmd.bang })
end, {
   nargs = '+',
   bang = true,
   complete = pack_complete,
   desc = 'Remove plugins from disk (! removes even active ones)',
})

vim.api.nvim_create_user_command('PackClean', function()
   local inactive = vim.tbl_map(
      function(p) return p.spec.name end,
      vim.tbl_filter(function(p) return not p.active end, vim.pack.get(nil, { info = false }))
   )
   if #inactive == 0 then
      vim.notify('No inactive plugins to clean', vim.log.levels.INFO)
      return
   end
   local prompt = 'Remove inactive plugins?\n' .. table.concat(inactive, '\n')
   if vim.fn.confirm(prompt, '&Yes\n&No', 2) == 1 then
      vim.pack.del(inactive)
   end
end, { desc = 'Remove plugins on disk that are not active in this session' })

vim.api.nvim_create_user_command('PackList', function()
   for _, p in ipairs(vim.pack.get(nil, { info = false })) do
      local hl = p.active and 'Normal' or 'Comment'
      local line = string.format(
         '%s %-28s %-8s %s',
         p.active and '●' or '○', p.spec.name, p.rev:sub(1, 8), p.spec.src
      )
      vim.api.nvim_echo({ { line, hl } }, false, {})
   end
end, { desc = 'List plugins managed by vim.pack' })

-- Background update check on launch. vim.pack's own fetch blocks the editor,
-- so a separate headless Nvim (with --clean, so it loads no config and reads
-- plugin specs from the lockfile) fetches every plugin and reports which ones
-- have a newer target revision. Nothing is applied: run :PackUpdate for that.
local function check_updates()
   local script = [[
      local names = {}
      for _, p in ipairs(vim.pack.get(nil, { offline = false })) do
         if p.rev_to and p.rev ~= p.rev_to then names[#names + 1] = p.spec.name end
      end
      io.stdout:write(vim.json.encode(names))
   ]]
   vim.system(
      { vim.v.progpath, '--clean', '--headless', '-c', 'lua ' .. script, '-c', 'qa!' },
      { text = true, timeout = 120000 },
      vim.schedule_wrap(function(res)
         local ok, names = pcall(vim.json.decode, res.stdout or '')
         if res.code ~= 0 or not ok or type(names) ~= 'table' then
            return -- offline or fetch failed: stay quiet
         end
         if #names > 0 then
            vim.notify(
               ('%d plugin update%s available (:PackUpdate): %s'):format(
                  #names, #names == 1 and '' or 's', table.concat(names, ', ')),
               vim.log.levels.INFO
            )
         end
      end)
   )
end

if #vim.api.nvim_list_uis() > 0 then
   vim.api.nvim_create_autocmd('VimEnter', {
      group = vim.api.nvim_create_augroup('config_pack_check', { clear = true }),
      once = true,
      callback = function() vim.defer_fn(check_updates, 2000) end,
   })
end
