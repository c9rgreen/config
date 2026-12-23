-- openspec.status — the active OpenSpec change, for the statusline.
--
-- section() returns the change being worked on and how far along it is, or ''
-- outside an OpenSpec project. It never runs openspec itself: the changes are
-- read once, then again whenever the working directory or the project's
-- openspec/changes directory changes (from Neovim, the shell or an agent).

local M = {}

local ICON = '§'

-- `changes` is what `openspec list` reports, most recently modified first,
-- and `next` maps a change without tasks to the artifact to write next.
local state = { started = false, changes = {}, next = {} }

-- Counts refreshes, so that results a newer one overtook are dropped.
local generation = 0

local watch = { handle = nil, dir = nil }
local debounce

-- Run `openspec <args> --json` in `cwd` and call `cb(data)` on the main loop,
-- with nil when it fails or prints something else.
local function run(args, cwd, cb)
   local cmd = vim.list_extend({ 'openspec' }, args)
   table.insert(cmd, '--json')
   -- vim.system raises when the directory has been deleted.
   local ok = pcall(vim.system, cmd, { text = true, stdin = false, cwd = cwd }, function(res)
      local decoded, data = pcall(vim.json.decode, res.stdout or '', { luanil = { object = true, array = true } })
      vim.schedule(function() cb(decoded and type(data) == 'table' and data or nil) end)
   end)
   if not ok then
      vim.schedule(function() cb(nil) end)
   end
end

-- Refresh once a burst of writes has settled.
local function refresh_soon()
   debounce:stop()
   debounce:start(200, 0, vim.schedule_wrap(M.refresh))
end

-- Watch `dir`, or nothing when it is nil, in place of the last one.
local function watch_dir(dir)
   if dir and not vim.uv.fs_stat(dir) then
      dir = nil
   end
   if dir == watch.dir then
      return
   end
   if watch.handle then
      watch.handle:stop()
      watch.handle:close()
   end
   watch.handle, watch.dir = nil, nil
   local handle = dir and vim.uv.new_fs_event()
   if not handle then
      return
   end
   if handle:start(dir, { recursive = true }, refresh_soon) then
      watch.handle, watch.dir = handle, dir
   else
      handle:close()
   end
end

function M.refresh()
   generation = generation + 1
   local current = generation
   local cwd = vim.fn.getcwd()

   local function finish(changes, next_artifact)
      state.changes, state.next = changes, next_artifact
      vim.cmd.redrawstatus({ bang = true })
   end

   run({ 'list' }, cwd, function(list)
      if current ~= generation then
         return
      end
      local root = list and list.root and list.root.path
      watch_dir(root and vim.fs.joinpath(root, 'openspec', 'changes'))
      local changes = root and list.changes or {}

      local planning = vim.iter(changes):any(function(c) return (c.totalTasks or 0) == 0 end)
      if not planning then
         finish(changes, {})
         return
      end
      run({ 'status', '--all' }, cwd, function(status)
         if current ~= generation then
            return
         end
         local next_artifact = {}
         for _, change in ipairs(status and status.changes or {}) do
            for _, artifact in ipairs(change.artifacts or {}) do
               if artifact.status == 'ready' then
                  next_artifact[change.changeName] = artifact.id
                  break
               end
            end
         end
         finish(changes, next_artifact)
      end)
   end)
end

function M.start()
   if state.started then
      return
   end
   state.started = true
   -- Without OpenSpec there is nothing to show, and running it would raise.
   if vim.fn.executable('openspec') ~= 1 then
      return
   end
   debounce = assert(vim.uv.new_timer())
   local group = vim.api.nvim_create_augroup('openspec.status', { clear = true })
   vim.api.nvim_create_autocmd({ 'DirChanged', 'FocusGained' }, {
      group = group,
      callback = function() M.refresh() end,
   })
   -- For the first change in a project, and where directories can't be
   -- watched recursively.
   vim.api.nvim_create_autocmd('BufWritePost', {
      group = group,
      pattern = '*/openspec/*',
      callback = refresh_soon,
   })
   M.refresh()
end

-- The change the current buffer belongs to, else the latest one, or nil.
function M.active()
   M.start()
   local name = vim.api.nvim_buf_get_name(0):match('/openspec/changes/([^/]+)/')
   for _, change in ipairs(state.changes) do
      if change.name == name then
         return change
      end
   end
   return state.changes[1]
end

-- Statusline text: the change's name, then its finished tasks, a tick once
-- they are all done, or the artifact to write next while it has no tasks,
-- then the number of other active changes. `opts.max` caps the name's width
-- (default 24), and with `opts.trunc_width` a window narrower than that
-- shows the progress alone.
function M.section(opts)
   opts = opts or {}
   local change = M.active()
   if not change then
      return ''
   end

   local done, total = change.completedTasks or 0, change.totalTasks or 0
   local progress
   if total == 0 then
      progress = state.next[change.name] and '→ ' .. state.next[change.name]
   else
      progress = done >= total and '✓' or ('%d/%d'):format(done, total)
   end

   if opts.trunc_width then
      local width = vim.o.laststatus == 3 and vim.o.columns or vim.api.nvim_win_get_width(0)
      if width < opts.trunc_width then
         return progress and ICON .. ' ' .. progress or ''
      end
   end

   local name = change.name
   local max = opts.max or 24
   if vim.fn.strchars(name) > max then
      name = vim.fn.strcharpart(name, 0, max - 1) .. '…'
   end
   local parts = { ICON, (name:gsub('%%', '%%%%')) }
   if progress then
      table.insert(parts, progress)
   end
   if #state.changes > 1 then
      table.insert(parts, '+' .. (#state.changes - 1))
   end
   return table.concat(parts, ' ')
end

return M
