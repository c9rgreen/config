-- tumbleweed.task.print — a report on paper, typeset as a PDF by Typst.
--
-- What prints is the report on screen, from the tasks its buffer already
-- holds, so the page matches the view (closed folds included); a report
-- named explicitly comes fresh from `task export <report>` instead. Dates are formatted here,
-- in local time and absolute (a relative "2d" goes stale on paper), and the
-- lot is written as JSON for print.typ, next to this file, to lay out with
-- a checkbox per task. The PDF goes to the default viewer, or to
-- `config.print.command` (such as { 'lp' }) to skip it.

local cli = require('tumbleweed.task.cli')

local M = {}

local function notify(msg, level)
   vim.notify(msg, level or vim.log.levels.INFO, { title = 'task' })
end

-- Mon Dec 14, with the time when there is one and the year when it is not
-- this year's.
local function date(s)
   local t = cli.epoch(s)
   if not t then
      return nil
   end
   local out = ('%s %d'):format(os.date('%a %b', t), tonumber(os.date('%d', t)))
   if os.date('%Y', t) ~= os.date('%Y') then
      out = out .. os.date(', %Y', t)
   end
   if os.date('%H:%M', t) ~= '00:00' then
      out = out .. os.date(' %H:%M', t)
   end
   return out
end

-- Dec 9, for annotations, with the year when it is not this year's.
local function day(t)
   local out = ('%s %d'):format(os.date('%b', t), tonumber(os.date('%d', t)))
   return os.date('%Y', t) == os.date('%Y') and out or (out .. os.date(', %Y', t))
end

-- Overdue, or due within two days, as the report buffer colors them.
local function due_state(s)
   local t = cli.epoch(s)
   if not t then
      return nil
   end
   local left = t - os.time()
   return left < 0 and 'overdue' or left < 2 * 86400 and 'soon' or nil
end

local function one_line(s)
   return (s:gsub('[\r\n]+', ' '))
end

local function item(t)
   local annotations = {}
   for _, a in ipairs(t.annotations or {}) do
      local when = cli.epoch(a.entry)
      annotations[#annotations + 1] = {
         date = when and day(when) or '',
         text = one_line(a.description),
      }
   end
   return {
      description = one_line(t.description),
      tags = t.tags or {},
      priority = t.priority or '',
      due = date(t.due) or '',
      due_state = due_state(t.due) or '',
      scheduled = date(t.scheduled) or '',
      active = t.start ~= nil,
      annotations = annotations,
   }
end

-- Tasks grouped by project in the order of each project's first task,
-- as the report buffer groups them.
local function group(tasks)
   local order, groups = {}, {}
   for _, t in ipairs(tasks) do
      local p = t.project or ''
      if not groups[p] then
         groups[p] = { project = p, tasks = {} }
         order[#order + 1] = groups[p]
      end
      table.insert(groups[p].tasks, t)
   end
   return order
end

-- `groups` is a list of { project, tasks, closed }. A closed group prints
-- as its heading and count alone, as a closed fold shows it.
local function document(report, filter, groups)
   local count, out = 0, {}
   for _, g in ipairs(groups) do
      count = count + #g.tasks
      out[#out + 1] = {
         project = g.project == '' and '(no project)' or g.project,
         count = #g.tasks,
         tasks = g.closed and {} or vim.tbl_map(item, g.tasks),
      }
   end
   return {
      title = report:sub(1, 1):upper() .. report:sub(2),
      filter = filter,
      generated = os.date('%A, %B ') .. tonumber(os.date('%d')) .. os.date(', %Y at %H:%M'),
      count = count,
      paper = require('tumbleweed').config.task.print.paper,
      groups = out,
   }
end

local function deliver(pdf)
   local command = require('tumbleweed').config.task.print.command
   if not command then
      return vim.ui.open(pdf)
   end
   local cmd = vim.list_extend(vim.deepcopy(command), { pdf })
   vim.system(cmd, { text = true }, vim.schedule_wrap(function(res)
      if res.code ~= 0 then
         return notify(cli.message(res), vim.log.levels.ERROR)
      end
      notify('Sent ' .. vim.fs.basename(pdf) .. ' to ' .. command[1])
   end))
end

local function typeset(report, filter, groups)
   local template = vim.api.nvim_get_runtime_file('lua/tumbleweed/task/print.typ', false)[1]
   if not template then
      return notify('Cannot find lua/tumbleweed/task/print.typ', vim.log.levels.ERROR)
   end
   if vim.fn.executable('typst') == 0 then
      return notify('Printing needs typst on $PATH', vim.log.levels.ERROR)
   end
   local dir = vim.fs.joinpath(vim.fn.stdpath('cache'), 'tumbleweed')
   vim.fn.mkdir(dir, 'p')
   local base = vim.fs.joinpath(dir, (report:gsub('[^%w_-]', '_')))
   local json, pdf = base .. '.json', base .. '.pdf'
   local f = assert(io.open(json, 'w'))
   f:write(vim.json.encode(document(report, filter, groups)))
   f:close()
   -- The root is / so the template can read the JSON from the cache.
   local cmd = { 'typst', 'compile', '--root', '/', '--input', 'data=' .. json, template, pdf }
   vim.system(cmd, { text = true }, vim.schedule_wrap(function(res)
      if res.code ~= 0 then
         return notify('typst: ' .. cli.message(res), vim.log.levels.ERROR)
      end
      deliver(pdf)
   end))
end

-- Typeset `report`, narrowed by `filter`, fresh from Taskwarrior.
function M.report(report, filter)
   cli.export(cli.split(filter), report, function(tasks, err)
      if not tasks then
         return notify(err, vim.log.levels.ERROR)
      end
      typeset(report, filter, group(tasks))
   end)
end

-- Typeset a report buffer as `win` shows it: its report and filter, its
-- tasks in their order, and its closed folds.
function M.view(buf, win)
   local snap = require('tumbleweed.task.view').snapshot(buf, win)
   typeset(snap.report, snap.filter, snap.groups)
end

-- Typeset the report on screen: the current window's, or else one in
-- another window of this tab page (such as the panel). With none, the
-- default report.
function M.current()
   local state = require('tumbleweed.task.view').state
   local wins = vim.api.nvim_tabpage_list_wins(0)
   table.insert(wins, 1, vim.api.nvim_get_current_win())
   for _, win in ipairs(wins) do
      local buf = vim.api.nvim_win_get_buf(win)
      if state[buf] then
         return M.view(buf, win)
      end
   end
   M.report(require('tumbleweed').config.task.report, '')
end

return M
