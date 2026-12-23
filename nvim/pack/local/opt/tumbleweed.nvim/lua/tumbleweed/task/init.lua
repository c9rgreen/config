-- tumbleweed.task — Taskwarrior in Neovim.
--
-- :Task [report] [filter]  opens a report buffer (next by default)
-- :Task add [input]        adds a task, as `task add` would; bare, opens the
--                          capture float (tumbleweed.task.capture)
-- :Task context [name|none]  switches context, as `task context` would;
--                          bare, picks one
-- :Task rename <project> [name]  renames a project and its subprojects
-- :Task print [report] [filter]  typesets a report as a PDF (needs typst);
--                          bare, the report on screen as shown, folds and
--                          all; <leader>P does the same
-- In a report buffer, :Add, :Context, :Rename and :Print are short for
-- :Task add, :Task context, :Task rename and :Task print.
-- require('tumbleweed.task.pick').open()  picks from pending tasks with mini.pick
--
-- Taskwarrior stays the only store: every view is read from `task export`
-- and every change is a `task` command, so the shell and this plugin never
-- disagree. The taskrc is the one the fish `task` wrapper uses, chosen by
-- 'background' here as the wrapper chooses it by the macOS appearance, so
-- UDAs, hooks and urgency coefficients all match.

local cli = require('tumbleweed.task.cli')

local M = {}

local function config() return require('tumbleweed').config.task end

-- Start or stop the periodic sync to match the config. Safe to call again.
local sync_timer
function M.auto_sync()
   if sync_timer then
      sync_timer:stop()
      sync_timer:close()
      sync_timer = nil
   end
   if not config().auto_sync then
      return
   end
   local ms = config().sync_interval * 1000
   sync_timer = vim.uv.new_timer()
   sync_timer:start(ms, ms, vim.schedule_wrap(function()
      require('tumbleweed.task.actions').sync({ quiet = true })
   end))
end

-- Highlight groups, linked so they follow the colorscheme. They are set
-- again after every :colorscheme, which clears default links.
function M.highlights()
   local links = {
      TumbleweedTaskProject = 'Title',
      TumbleweedTaskCount = 'Comment',
      TumbleweedTaskBarLabel = 'Comment',
      TumbleweedTaskBarName = 'Title',
      TumbleweedTaskUrgency = 'Special',
      TumbleweedTaskUrgencyValue = 'Comment',
      TumbleweedTaskTag = 'Comment',
      TumbleweedTaskActive = 'DiagnosticOk',
      TumbleweedTaskOverdue = 'DiagnosticError',
      TumbleweedTaskDueSoon = 'DiagnosticWarn',
      TumbleweedTaskDue = 'Comment',
      TumbleweedTaskPriorityH = 'DiagnosticError',
      TumbleweedTaskPriorityM = 'DiagnosticWarn',
      TumbleweedTaskPriorityL = 'DiagnosticHint',
      TumbleweedTaskEmpty = 'Comment',
      TumbleweedTaskError = 'DiagnosticError',
      TumbleweedTaskCaptureText = 'Normal',
      TumbleweedTaskCaptureAttr = 'Special',
      TumbleweedTaskCaptureTag = 'Identifier',
      TumbleweedTaskCaptureDate = 'Number',
      TumbleweedTaskCaptureHint = 'Comment',
      TumbleweedTaskCalendarHeader = 'Comment',
      TumbleweedTaskCalendarWeek = 'LineNr',
      TumbleweedTaskCalendarToday = 'Title',
      TumbleweedTaskCalendarSelected = 'IncSearch',
      TumbleweedTaskCalendarWeekend = 'Comment',
      TumbleweedTaskCalendarOther = 'NonText',
      TumbleweedTaskCalendarDue = 'DiagnosticWarn',
      TumbleweedTaskHelpKey = 'Special',
      TumbleweedTaskHelpNote = 'Comment',
   }
   for group, link in pairs(links) do
      vim.api.nvim_set_hl(0, group, { link = link, default = true })
   end

   -- The powerline window bar: block A for the report, block B for its
   -- filter and the count, and the fill between them, taken from the
   -- statusline's mode, info and filename blocks when mini.statusline
   -- defines them, and a wedge for each boundary (the nearer block's
   -- background as foreground over the farther one's).
   local function get(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
   local function block(name, fallback)
      local hl = get(name)
      return hl.bg and { fg = hl.fg, bg = hl.bg } or fallback
   end
   local a = block('MiniStatuslineModeNormal', { fg = get('Normal').bg, bg = get('Title').fg })
   local b = block('MiniStatuslineDevinfo', { fg = get('StatusLine').fg, bg = get('StatusLine').bg })
   local fill = block('MiniStatuslineFilename', { fg = get('Normal').fg, bg = get('CursorLine').bg })
   local bar = {
      TumbleweedTaskBarA = { fg = a.fg, bg = a.bg, bold = true },
      TumbleweedTaskBarB = b,
      TumbleweedTaskBarFill = fill,
      TumbleweedTaskBarASep = { fg = a.bg, bg = b.bg },
      TumbleweedTaskBarAEnd = { fg = a.bg, bg = fill.bg },
      TumbleweedTaskBarBSep = { fg = b.bg, bg = fill.bg },
   }
   for group, hl in pairs(bar) do
      hl.default = true
      vim.api.nvim_set_hl(0, group, hl)
   end
end

-- :Task's argument line. A first word naming a report selects it, and the
-- rest is the filter; otherwise the whole line is the filter.
function M.command(args, mods)
   local words = cli.split(args)
   if words[1] == 'add' then
      local line = vim.trim(args:gsub('^%s*add', '', 1))
      if line == '' then
         return require('tumbleweed.task.capture').open()
      end
      return require('tumbleweed.task.actions').add_line(line, { notify = true })
   end
   if words[1] == 'context' then
      if #words > 2 then
         return vim.notify('Usage: :Task context [name|none]', vim.log.levels.ERROR, { title = 'task' })
      end
      if words[2] then
         return require('tumbleweed.task.actions').set_context(words[2])
      end
      return require('tumbleweed.task.actions').context()
   end
   if words[1] == 'rename' then
      if #words < 2 or #words > 3 then
         return vim.notify('Usage: :Task rename {project} [{name}]', vim.log.levels.ERROR, { title = 'task' })
      end
      return require('tumbleweed.task.actions').rename_project(words[2], words[3])
   end
   local printing = words[1] == 'print'
   if printing then
      args = args:gsub('^%s*print', '', 1)
      table.remove(words, 1)
      -- No report or filter: the report on screen, as it is shown.
      if #words == 0 then
         return require('tumbleweed.task.print').current()
      end
   end
   local report = config().report
   if words[1] and vim.tbl_contains(cli.report_names(), words[1]) then
      report = words[1]
      args = args:gsub('^%s*' .. vim.pesc(report), '', 1)
   end
   if printing then
      return require('tumbleweed.task.print').report(report, vim.trim(args))
   end
   require('tumbleweed.task.view').open(report, vim.trim(args), mods)
end

-- Completion -------------------------------------------------------------------

local ATTRS = { 'project', 'priority', 'due', 'scheduled', 'wait', 'until', 'recur', 'status', 'depends', 'description' }
local VALUES = {
   priority = { 'H', 'M', 'L' },
   status = { 'pending', 'waiting', 'completed', 'deleted', 'recurring' },
   recur = { 'daily', 'weekdays', 'weekly', 'biweekly', 'monthly', 'quarterly', 'yearly' },
}
local DATE_ATTRS = { due = true, scheduled = true, wait = true, ['until'] = true }
local DATES = {
   'today', 'tomorrow', 'yesterday', 'now', 'eod', 'eow', 'eom', 'eoy', 'sow', 'som',
   'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday', 'someday',
}

-- Taskwarrior accepts any unambiguous prefix of an attribute name (pro:).
local function attribute(name)
   for _, a in ipairs(ATTRS) do
      if a == name then
         return a
      end
   end
   for _, a in ipairs(ATTRS) do
      if vim.startswith(a, name) then
         return a
      end
   end
end

-- Completion for the due-date prompt, where the whole line is the date.
function M.complete_date(lead)
   return vim.tbl_filter(function(d) return vim.startswith(d, lead) end, DATES)
end

-- Completion for the new-project prompt.
function M.complete_project(lead)
   return vim.tbl_filter(function(p) return vim.startswith(p, lead) end, cli.projects())
end

-- Completion for the tag prompt: the word under the cursor, keeping its
-- + or - sign. input() may pass the whole line as the lead, in which case
-- the words before this one go back in front of each match.
function M.complete_tag(lead, line, pos)
   local before = line:sub(1, pos)
   local head, word = before:match('^(.-)(%S*)$')
   local sign, name = word:match('^([+-]?)(.*)$')
   local keep = lead == before and head or ''
   local out = {}
   for _, tag in ipairs(cli.tags()) do
      if vim.startswith(tag, name) then
         out[#out + 1] = keep .. sign .. tag
      end
   end
   return out
end

function M.complete(lead, line, pos)
   local words = vim.split(line:sub(1, pos), '%s+', { trimempty = true })
   table.remove(words, 1)
   if lead ~= '' then
      table.remove(words)
   end
   local out = {}
   local function add(list, prefix)
      for _, v in ipairs(list) do
         v = (prefix or '') .. v
         if vim.startswith(v, lead) then
            out[#out + 1] = v
         end
      end
   end

   local name = lead:match('^(%w+):')
   if name then
      local attr = attribute(name)
      if attr == 'project' then
         add(cli.projects(), name .. ':')
      elseif VALUES[attr] then
         add(VALUES[attr], name .. ':')
      elseif DATE_ATTRS[attr] then
         add(DATES, name .. ':')
      end
      return out
   end
   if lead:match('^[+-]') then
      add(cli.tags(), lead:sub(1, 1))
      return out
   end
   if words[1] == 'context' then
      if #words == 1 then
         add(cli.contexts())
         add({ 'none' })
      end
      return out
   end
   if words[1] == 'rename' then
      if #words <= 2 then
         -- Quoted as they have to be typed. A name with a space cannot be
         -- completed past it, since the command line splits there.
         add(vim.tbl_map(function(p) return p:find('%s') and ('"' .. p .. '"') or p end, cli.all_projects()))
      end
      return out
   end
   if #words == 0 then
      add({ 'add', 'context', 'print', 'rename' })
      add(cli.report_names())
   elseif #words == 1 and words[1] == 'print' then
      add(cli.report_names())
   end
   add(vim.tbl_map(function(a) return a .. ':' end, ATTRS))
   return out
end

return M
