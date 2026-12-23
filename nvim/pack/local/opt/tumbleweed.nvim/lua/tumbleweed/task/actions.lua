-- tumbleweed.task.actions — changes made to tasks, shared by the report buffer, the
-- task form and the picker. Each takes a list of tasks as exported (so
-- toggles can read the current state) and refreshes every open report once
-- Taskwarrior has finished.

local cli = require('tumbleweed.task.cli')

local M = {}

local function uuids(tasks)
   return vim.tbl_map(function(t) return t.uuid end, tasks)
end

local function cmd(tasks, ...)
   return vim.list_extend(uuids(tasks), { ... })
end

local function notify(msg, level)
   vim.notify(msg, level or vim.log.levels.INFO, { title = 'task' })
end

local function finish(res, focus)
   if res and res.code ~= 0 then
      notify(cli.message(res), vim.log.levels.ERROR)
   end
   cli.invalidate()
   local view = require('tumbleweed.task.view')
   view.note_write()
   view.refresh_all({ focus = focus })
end

-- Run commands one after another and refresh once at the end, stopping at
-- the first failure. `cb(ok, message, done)` hears how it went, `done` being
-- how many commands succeeded.
function M.run_all(cmds, focus, cb)
   local i = 0
   local function step(res)
      if res and res.code ~= 0 then
         finish(nil)
         return cb(false, cli.message(res), i - 1)
      end
      i = i + 1
      if i > #cmds then
         finish(nil, focus)
         return cb(true, nil, #cmds)
      end
      cli.run(cmds[i], step)
   end
   step()
end

local function sequence(cmds, focus)
   M.run_all(cmds, focus, function(ok, message)
      if not ok then
         notify(message, vim.log.levels.ERROR)
      end
   end)
end

local function plural(tasks)
   return #tasks == 1 and ("'" .. tasks[1].description .. "'") or (#tasks .. ' tasks')
end

function M.done(tasks)
   sequence({ cmd(tasks, 'done') })
end

function M.delete(tasks)
   if vim.fn.confirm('Delete ' .. plural(tasks) .. '?', '&Yes\n&No', 2) == 1 then
      sequence({ cmd(tasks, 'delete') })
   end
end

-- Stop the started tasks and start the rest. With Taskwarrior's on-modify
-- Timewarrior hook installed, this also starts and stops tracking.
function M.toggle(tasks)
   local started = vim.tbl_filter(function(t) return t.start ~= nil end, tasks)
   local stopped = vim.tbl_filter(function(t) return t.start == nil end, tasks)
   local cmds = {}
   if #started > 0 then
      cmds[#cmds + 1] = cmd(started, 'stop')
   end
   if #stopped > 0 then
      cmds[#cmds + 1] = cmd(stopped, 'start')
   end
   sequence(cmds)
end

local LEVELS = { '', 'L', 'M', 'H' }
local RANK = { [''] = 1, L = 2, M = 3, H = 4 }

-- Move each task's priority one step up (1) or down (-1), none being lowest.
function M.priority(tasks, step)
   local by_level = {}
   for _, t in ipairs(tasks) do
      local rank = RANK[t.priority or ''] or 1
      local level = LEVELS[math.min(4, math.max(1, rank + step))]
      if level ~= (t.priority or '') then
         by_level[level] = by_level[level] or {}
         table.insert(by_level[level], t)
      end
   end
   local cmds = {}
   for level, group in pairs(by_level) do
      cmds[#cmds + 1] = cmd(group, 'modify', 'priority:' .. level)
   end
   if #cmds > 0 then
      sequence(cmds)
   end
end

function M.annotate(tasks)
   vim.ui.input({ prompt = 'Annotate ' .. plural(tasks) .. ': ' }, function(text)
      if text and vim.trim(text) ~= '' then
         sequence({ cmd(tasks, 'annotate', text) })
      end
   end)
end

-- Set or clear the due date. With one task the prompt starts from its
-- current date; an empty answer removes the date. Tab completes
-- Taskwarrior's date keywords (tomorrow, eow, friday and so on).
function M.due(tasks)
   local current = (#tasks == 1 and tasks[1].due) and cli.iso(tasks[1].due) or ''
   vim.ui.input({
      prompt = 'Due ' .. plural(tasks) .. ' (empty clears): ',
      default = current,
      completion = "customlist,v:lua.require'tumbleweed.task'.complete_date",
   }, function(value)
      if not value then
         return
      end
      value = vim.trim(value)
      local any_due = vim.iter(tasks):any(function(t) return t.due ~= nil end)
      if (value ~= '' and value == current) or (value == '' and not any_due) then
         return notify('No changes')
      end
      sequence({ cmd(tasks, 'modify', 'due:' .. value) })
   end)
end

-- Set the due date to a Taskwarrior date expression, or clear it with ''.
function M.set_due(tasks, value)
   sequence({ cmd(tasks, 'modify', 'due:' .. value) })
end

-- Pick the due date from a calendar. Each task keeps its time of day, and
-- one with no due date gets the end of the day.
function M.pick_due(tasks)
   local calendar = require('tumbleweed.task.calendar')
   calendar.open({
      title = 'due',
      at = cli.epoch(tasks[1].due),
      cb = function(day)
         if not day then
            return
         end
         -- Tasks that get the same date share a command, and so an undo.
         local cmds, by_date = {}, {}
         for _, t in ipairs(tasks) do
            local _, at = calendar.text(day, cli.epoch(t.due), true)
            local date = os.date('%Y-%m-%dT%H:%M:%S', at)
            if not by_date[date] then
               by_date[date] = {}
               cmds[#cmds + 1] = by_date[date]
               by_date[date].date = date
            end
            table.insert(by_date[date], t)
         end
         sequence(vim.tbl_map(function(group)
            return vim.list_extend(uuids(vim.list_slice(group)), { 'modify', 'due:' .. group.date })
         end, cmds))
      end,
   })
end

-- Move each task's due date by `days` (negative is earlier), keeping its
-- time of day. A task with no due date starts from the end of today.
function M.shift_due(tasks, days)
   local cmds = {}
   for _, t in ipairs(tasks) do
      local d = os.date('*t', cli.epoch(t.due) or os.time())
      if not t.due then
         d.hour, d.min, d.sec = 23, 59, 59
      end
      -- os.time normalizes the day across months and DST.
      d.day, d.isdst = d.day + days, nil
      cmds[#cmds + 1] = cmd({ t }, 'modify', 'due:' .. os.date('%Y-%m-%dT%H:%M:%S', os.time(d)))
   end
   sequence(cmds)
end

-- Keys that set a due date in one stroke, for the report:
-- { lhs, fn(tasks, count), desc }. Each date is the end of its day, since
-- today, tomorrow and day names mean midnight at the start.
function M.due_keys()
   local keys = {}
   local function due(lhs, value, desc)
      keys[#keys + 1] = { lhs, function(tasks) M.set_due(tasks, value) end, desc }
   end
   due('wd', 'eod', 'Due today')
   due('wt', 'eod+1d', 'Due tomorrow')
   due('ww', 'eoww', 'Due at the end of the work week')
   due('wm', 'monday+1d-1s', 'Due next Monday')
   due('wn', 'eod+1wk', 'Due a week from today')
   due('wM', 'eom', 'Due at the end of the month')
   for n = 1, 9 do
      due('w' .. n, 'eod+' .. n .. 'd', ('Due in %d day%s'):format(n, n == 1 and '' or 's'))
   end
   due('wx', '', 'Clear the due date')
   keys[#keys + 1] = { '>', function(tasks, count) M.shift_due(tasks, count) end, 'Due a day later' }
   keys[#keys + 1] = { '<', function(tasks, count) M.shift_due(tasks, -count) end, 'Due a day earlier' }
   return keys
end

-- Add tags, or remove them with a leading -. Bare words are added, so
-- "work urgent" and "+work +urgent" do the same. With one task the prompt
-- names its current tags. Tab completes the tags in use.
function M.tag(tasks)
   local current = #tasks == 1 and tasks[1].tags
   vim.ui.input({
      prompt = 'Tag ' .. plural(tasks) .. (current and (' (now ' .. table.concat(current, ' ') .. ')') or '') .. ': ',
      completion = "customlist,v:lua.require'tumbleweed.task'.complete_tag",
   }, function(line)
      if not line then
         return
      end
      local args, changed = {}, false
      for _, word in ipairs(vim.split(line, '%s+', { trimempty = true })) do
         local sign, name = word:match('^([+-]?)([^+-].*)$')
         if name then
            local remove = sign == '-'
            args[#args + 1] = (remove and '-' or '+') .. name
            changed = changed or vim.iter(tasks):any(function(t)
               return vim.list_contains(t.tags or {}, name) == remove
            end)
         end
      end
      if #args == 0 then
         return
      end
      if not changed then
         return notify('No changes')
      end
      sequence({ cmd(tasks, 'modify', unpack(args)) })
   end)
end

-- Choose a project from the ones in use, fuzzy-matched with mini.pick when
-- it is there. The current project is named in the prompt rather than
-- listed, so a query never lands back on it. "New project" asks for a name
-- (starting from the current one, so adding ".sub" is quick) and "No
-- project" clears it.
local NEW = { label = 'New project…' }
local NONE = { label = 'No project' }

function M.project(tasks)
   local current = #tasks == 1 and tasks[1].project or nil
   local items = {}
   for _, p in ipairs(cli.projects()) do
      if p ~= current then
         items[#items + 1] = p
      end
   end
   items[#items + 1] = NEW
   if vim.iter(tasks):any(function(t) return t.project ~= nil end) then
      items[#items + 1] = NONE
   end

   local function set(project)
      if vim.iter(tasks):all(function(t) return (t.project or '') == project end) then
         return notify('No changes')
      end
      sequence({ cmd(tasks, 'modify', 'project:' .. project) })
   end

   local ok, pick = pcall(require, 'mini.pick')
   local select = ok and pick.ui_select or vim.ui.select
   select(items, {
      prompt = 'Project for ' .. plural(tasks) .. (current and (' (now ' .. current .. ')') or ''),
      format_item = function(item) return type(item) == 'table' and item.label or item end,
   }, function(choice)
      if choice == NEW then
         vim.ui.input({
            prompt = 'New project: ',
            default = current or '',
            completion = "customlist,v:lua.require'tumbleweed.task'.complete_project",
         }, function(name)
            name = name and vim.trim(name)
            if name and name ~= '' then
               set(name)
            end
         end)
      elseif choice == NONE then
         set('')
      elseif choice then
         set(choice)
      end
   end)
end

-- What renaming `old` to `new` does to the projects in `names`: a list of
-- { from, to } for it and its subprojects, and the names that already belong
-- to other projects, which it would be merged into. The order matters when
-- one name is inside the other: renaming web to web.old has to move web.old
-- out of the way first, and web.api to web the other way round.
function M.renames(names, old, new)
   local out, moving = {}, {}
   for _, name in ipairs(names) do
      if name == old or vim.startswith(name, old .. '.') then
         out[#out + 1] = { name, new .. name:sub(#old + 1) }
         moving[name] = true
      end
   end
   local inward = vim.startswith(new, old .. '.')
   table.sort(out, function(a, b)
      if #a[1] ~= #b[1] then
         return (#a[1] > #b[1]) == inward
      end
      return a[1] < b[1]
   end)
   local taken = vim.tbl_filter(function(name)
      return not moving[name] and vim.iter(out):any(function(r) return r[2] == name end)
   end, names)
   return out, taken
end

-- Whether a filter names a project or one of its subprojects.
local function names_project(filter, project)
   for _, word in ipairs(cli.split((filter:gsub('[()]', ' ')))) do
      local value = word:match('^pro%a*:(.*)$') or word:match('^pro%a*%.%a+:(.*)$')
      if value == project or value and vim.startswith(value, project .. '.') then
         return true
      end
   end
   return false
end

-- Contexts are defined in the shell and are not changed here, so say which
-- ones still filter by a renamed project.
local function check_contexts(old)
   cli.context(function(_, _, conf)
      local stale = {}
      for k, filter in pairs(conf) do
         local name = k:match('^context%.(.+)%.read$') or k:match('^context%.(.+)%.write$')
            or k:match('^context%.([^.]+)$')
         if name and not vim.tbl_contains(stale, name) and names_project(filter, old) then
            stale[#stale + 1] = name
         end
      end
      if #stale > 0 then
         table.sort(stale)
         notify(('Still filtering by %s: context %s'):format(old, table.concat(stale, ', ')), vim.log.levels.WARN)
      end
   end)
end

-- Rename a project and its subprojects on every task, finished ones
-- included. Without `new`, ask for it.
function M.rename_project(old, new)
   if not new then
      return vim.ui.input({
         prompt = 'Rename ' .. old .. ' to: ',
         default = old,
         completion = "customlist,v:lua.require'tumbleweed.task'.complete_project",
      }, function(name)
         if name then
            M.rename_project(old, name)
         end
      end)
   end
   new = vim.trim(new)
   if new == '' or new == old then
      return notify('No changes')
   end
   -- Taskwarrior lists the projects of tasks in every state here.
   cli.run({ '_unique', 'project' }, function(res)
      if res.code ~= 0 then
         return notify(cli.message(res), vim.log.levels.ERROR)
      end
      local renames, taken = M.renames(vim.split(res.stdout, '\n', { trimempty = true }), old, new)
      if #renames == 0 then
         return notify('No project ' .. old, vim.log.levels.WARN)
      end
      if #taken > 0 and vim.fn.confirm(
            ('%s already exists. Merge %s into it? They cannot be told apart afterwards.'):format(
               table.concat(taken, ', '), old), '&Yes\n&No', 2) ~= 1 then
         return
      end
      -- count, unlike modify, keeps to the active context unless told not to.
      local count_args = { 'rc.context=' }
      for i, r in ipairs(renames) do
         if i > 1 then
            count_args[#count_args + 1] = 'or'
         end
         count_args[#count_args + 1] = 'project.is:' .. r[1]
      end
      count_args[#count_args + 1] = 'count'
      cli.run(count_args, function(count)
         M.run_all(vim.tbl_map(function(r)
            return { 'project.is:' .. r[1], 'modify', 'project:' .. r[2] }
         end, renames), nil, function(ok, message, done)
            if not ok then
               return notify(('Renamed %d of %d projects: %s'):format(done, #renames, message), vim.log.levels.ERROR)
            end
            local n = tonumber(vim.trim(count.stdout or '')) or 0
            notify(('Renamed %s to %s: %d task%s%s'):format(old, new, n, n == 1 and '' or 's',
               #renames > 1 and (' in %d projects'):format(#renames) or ''))
            check_contexts(old)
         end)
      end)
   end)
end

-- A float over most of the editor.
local function float_config(title)
   local cols, lines = vim.o.columns, vim.o.lines - vim.o.cmdheight
   local width = math.max(math.min(cols - 4, math.max(math.floor(cols * 0.9), 40)), 1)
   local height = math.max(math.min(lines - 4, math.max(math.floor(lines * 0.85), 10)), 1)
   return {
      relative = 'editor',
      width = width,
      height = height,
      col = math.max(math.floor((cols - width) / 2), 0),
      row = math.max(math.floor((lines - height) / 2) - 1, 0),
      style = 'minimal',
      title = title,
      title_pos = 'center',
   }
end

-- Run `task edit` on one task in a floating terminal. Taskwarrior opens
-- rc.editor, $VISUAL or $EDITOR on the task and applies the file when the
-- editor quits. The float then closes and the reports refresh. If
-- Taskwarrior fails, the float stays open so its message can be read; q
-- closes it.
function M.edit(tasks)
   if #tasks ~= 1 then
      return notify('Edit one task at a time', vim.log.levels.WARN)
   end
   local t = tasks[1]
   local rc = cli.taskrc()
   local prev_win = vim.api.nvim_get_current_win()
   local buf = vim.api.nvim_create_buf(false, true)
   local title = ' task edit: ' .. t.description:gsub('[\r\n]+', ' ') .. ' '
   local win = vim.api.nvim_open_win(buf, true, float_config(title))
   vim.wo[win].winhighlight = 'NormalFloat:Normal'
   local augroup = vim.api.nvim_create_augroup('tumbleweed.task.edit.' .. buf, { clear = true })

   local function close()
      pcall(vim.api.nvim_del_augroup_by_id, augroup)
      if vim.api.nvim_win_is_valid(win) then
         vim.api.nvim_win_close(win, true)
      end
      if vim.api.nvim_buf_is_valid(buf) then
         vim.api.nvim_buf_delete(buf, { force = true })
      end
      if vim.api.nvim_win_is_valid(prev_win) then
         vim.api.nvim_set_current_win(prev_win)
      end
   end

   -- Set when the float is closed by hand, which stops the editor: that is
   -- not a failed edit.
   local dismissed = false
   local job = vim.fn.jobstart({ 'task', t.uuid, 'edit' }, {
      term = true,
      env = rc and { TASKRC = vim.fn.expand(rc) } or nil,
      on_exit = function(_, code)
         vim.schedule(function()
            if code == 0 or dismissed then
               close()
            else
               notify('task edit failed; press q to close it', vim.log.levels.ERROR)
               vim.keymap.set('n', 'q', close, { buffer = buf, nowait = true })
            end
            finish(nil, t.uuid)
         end)
      end,
   })
   if job <= 0 then
      close()
      return notify('Could not start task edit', vim.log.levels.ERROR)
   end

   -- Closing the float some other way ends the editor too.
   vim.api.nvim_create_autocmd('WinClosed', {
      group = augroup,
      pattern = tostring(win),
      once = true,
      callback = function()
         dismissed = true
         vim.fn.jobstop(job)
      end,
   })
   vim.api.nvim_create_autocmd('VimResized', {
      group = augroup,
      callback = function()
         if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_set_config(win, float_config(title))
         end
      end,
   })
   vim.cmd.startinsert()
end

function M.undo()
   sequence({ { 'undo' } })
end

-- Sync with the server set in sync.rc. It goes over the network, so say
-- when it starts and when it is done. A `quiet` sync (the periodic one)
-- says nothing, and reports a failure only when the last sync succeeded, so
-- being offline does not raise an error every few minutes.
local syncing, sync_failed = false, false
function M.sync(opts)
   local quiet = opts and opts.quiet
   if syncing then
      if not quiet then
         notify('Already syncing')
      end
      return
   end
   -- Checked before `syncing` is set: vim.system raises when task is missing,
   -- which would leave the flag stuck.
   if vim.fn.executable('task') ~= 1 then
      if not quiet then
         notify('task is not installed', vim.log.levels.ERROR)
      end
      return
   end
   syncing = true
   if not quiet then
      notify('Syncing…')
   end
   cli.run({ 'sync' }, function(res)
      syncing = false
      local ok = res.code == 0
      if ok and not quiet then
         notify('Synced')
      end
      local report = not (quiet and sync_failed)
      sync_failed = not ok
      finish(report and res or nil)
   end)
end

-- The attributes the modify prompt shows, in the order it shows them.
local EDITABLE = { 'project', 'priority', 'due', 'scheduled', 'wait', 'until', 'recur' }
local DATES = { due = true, scheduled = true, wait = true, ['until'] = true }

local function editable(t)
   local f = {}
   for _, k in ipairs(EDITABLE) do
      if t[k] then
         f[k] = DATES[k] and cli.iso(t[k]) or t[k]
      end
   end
   return f
end

local function quote(v)
   return v:find('%s') and ('"' .. v .. '"') or v
end

-- The modify prompt for one task: its description, then its attributes and
-- tags as Taskwarrior input.
local function prefill(t)
   local parts = { t.description }
   local f = editable(t)
   for _, k in ipairs(EDITABLE) do
      if f[k] then
         parts[#parts + 1] = k .. ':' .. quote(f[k])
      end
   end
   for _, tag in ipairs(t.tags or {}) do
      parts[#parts + 1] = '+' .. tag
   end
   return table.concat(parts, ' ')
end

-- Turn an edited prompt back into modify arguments by comparing it with the
-- task. A token naming a known attribute is that attribute, +word and -word
-- are tags, and the remaining words are the description. An attribute or tag
-- deleted from the prompt is removed from the task, which a plain modify
-- with the edited text would not do.
local function diff(t, line)
   local known = { description = true, depends = true }
   for _, k in ipairs(EDITABLE) do
      known[k] = true
   end
   for _, k in ipairs(cli.udas()) do
      known[k] = true
   end

   -- Taskwarrior accepts an unambiguous prefix of an attribute name (pro:).
   local function resolve(k)
      if known[k] then
         return k
      end
      local match
      for name in pairs(known) do
         if #k >= 2 and vim.startswith(name, k) then
            if match then
               return nil
            end
            match = name
         end
      end
      return match
   end

   -- The prompt starts with the description. While it is left as it was, it
   -- is set aside whole: a word in it such as "re:" or "+1" is text, not an
   -- attribute or a tag.
   local kept = line == t.description or vim.startswith(line, t.description .. ' ')
   if kept then
      line = line:sub(#t.description + 1)
   end

   local words, attrs, tags, extra = {}, {}, {}, {}
   for _, tok in ipairs(cli.split(line)) do
      local k, v = tok:match('^([%w_]+):(.*)$')
      k = k and resolve(k)
      if k then
         attrs[k] = v
      elseif tok:match('^%+%S') then
         tags[tok:sub(2)] = true
      elseif tok:match('^%-[^%s%d]') then
         extra[#extra + 1] = tok
      else
         words[#words + 1] = tok
      end
   end

   local args = {}
   local explicit = attrs.description
   attrs.description = nil
   local desc = explicit or table.concat(words, ' ')
   if kept and not explicit then
      -- Words typed after the attributes are added to the description.
      desc = #words > 0 and (t.description .. ' ' .. desc) or t.description
   end
   if desc ~= '' and desc ~= t.description and desc ~= table.concat(cli.split(t.description), ' ') then
      args[#args + 1] = 'description:' .. desc
   end

   local old = editable(t)
   for k, v in pairs(attrs) do
      if v ~= tostring(old[k] or t[k] or '') then
         args[#args + 1] = k .. ':' .. v
      end
   end
   for k in pairs(old) do
      if attrs[k] == nil then
         args[#args + 1] = k .. ':'
      end
   end

   local had = {}
   for _, tag in ipairs(t.tags or {}) do
      had[tag] = true
      if not tags[tag] then
         args[#args + 1] = '-' .. tag
      end
   end
   for tag in pairs(tags) do
      if not had[tag] then
         args[#args + 1] = '+' .. tag
      end
   end
   return vim.list_extend(args, extra)
end

-- One task: edit it in a prompt holding its current state. Several: type
-- modifications to apply to all of them.
function M.modify(tasks)
   if #tasks == 1 then
      local t = tasks[1]
      vim.ui.input({ prompt = 'Modify: ', default = prefill(t) }, function(line)
         if not line then
            return
         end
         local args = diff(t, line)
         if #args == 0 then
            return notify('No changes')
         end
         sequence({ cmd(tasks, 'modify', unpack(args)) })
      end)
   else
      vim.ui.input({ prompt = 'Modify ' .. #tasks .. ' tasks: ' }, function(line)
         if line and vim.trim(line) ~= '' then
            sequence({ cmd(tasks, 'modify', unpack(cli.split(line))) })
         end
      end)
   end
end

-- Add a task from a line of Taskwarrior input, in `opts.project` unless the
-- line names another. The new task's UUID comes back so the report cursor
-- can land on it. `opts.cb(ok, message)` is told how it went, and takes over
-- reporting a failure.
function M.add_line(line, opts)
   opts = opts or {}
   local args = { 'rc.verbose=new-uuid', 'add' }
   if opts.project then
      -- First, so that a project: in the line wins.
      args[#args + 1] = 'project:' .. opts.project
   end
   cli.run(vim.list_extend(args, cli.split(line)), function(res)
      if res.code ~= 0 then
         if opts.cb then
            return opts.cb(false, cli.message(res))
         end
         return finish(res)
      end
      if opts.notify then
         notify('Added: ' .. line)
      end
      finish(nil, res.stdout:match('(%x+%-%x+%-%x+%-%x+%-%x+)'))
      if opts.cb then
         opts.cb(true)
      end
   end)
end

-- The first link in the task's annotations.
function M.url(t)
   for _, a in ipairs(t.annotations or {}) do
      local url = a.description:match('https?://[^%s>)]+')
      if url then
         return url
      end
   end
end

function M.open_url(t)
   local url = M.url(t)
   if not url then
      return notify('No link on this task', vim.log.levels.WARN)
   end
   vim.ui.open(url)
end

-- Switch to a context by name, or clear it with 'none', as `task context`
-- does: the choice is written to the taskrc (or the context taskrc), so the
-- shell follows too.
function M.set_context(name)
   cli.set_context(name, function(res)
      if res.code == 0 then
         notify(name == 'none' and 'No context' or ('Context: ' .. name))
      end
      finish(res)
   end)
end

-- Pick a context from those defined, the active one marked, or none.
function M.context()
   cli.context(function(current)
      local names = cli.contexts()
      if #names == 0 then
         return notify('No contexts defined (task context define <name> <filter>)', vim.log.levels.WARN)
      end
      local active = current and current.name
      local choices = vim.list_extend({}, names)
      if active then
         choices[#choices + 1] = 'none'
      end
      vim.ui.select(choices, {
         prompt = 'Context',
         format_item = function(name)
            return name == active and (name .. ' (active)') or name
         end,
      }, function(name)
         if name and name ~= active then
            M.set_context(name)
         end
      end)
   end)
end

-- Pick one of the actions above for a set of tasks, for the picker's marks.
function M.choose(tasks)
   local choices = {
      { 'Done', M.done },
      { 'Start / stop', M.toggle },
      { 'Raise priority', function(ts) M.priority(ts, 1) end },
      { 'Lower priority', function(ts) M.priority(ts, -1) end },
      { 'Set due date', M.due },
      { 'Set project', M.project },
      { 'Tag', M.tag },
      { 'Modify', M.modify },
      { 'Edit in $EDITOR', M.edit },
      { 'Annotate', M.annotate },
      { 'Delete', M.delete },
   }
   vim.ui.select(choices, {
      prompt = plural(tasks),
      format_item = function(c) return c[1] end,
   }, function(choice)
      if choice then
         choice[2](tasks)
      end
   end)
end

return M
