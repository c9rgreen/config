-- tumbleweed.time — Timewarrior in Neovim.
--
-- :Timew [range] [tags]        opens the intervals in a range (today by
--                              default), narrowed to intervals with every tag
-- :Timew start|stop|continue|cancel|track|undo [args]
--                              runs that timew command
-- :Timew chart [day|week|month] [range] [tags]
--                              timew's own chart, in colour
-- require('tumbleweed.time.pick').open() switches to a recent tag set
-- require('tumbleweed.time.status').section()
--                              today's tracked time, for the statusline
--
-- Timewarrior stays the only store: every view is read from `timew export`
-- and every change is a `timew` command, so the shell, Taskwarrior's
-- on-modify hook and this plugin never disagree.

local M = {}

-- Highlight groups, linked so they follow the colorscheme and set again
-- after every :colorscheme. TumbleweedTimeStatusLong is the warning colour on the
-- statusline's fileinfo background, so it has to be resolved, not linked;
-- it is scheduled because mini.statusline's groups are restyled after the
-- colorscheme's own handlers.
function M.highlights()
   local links = {
      TumbleweedTimeTitle = 'Special',
      TumbleweedTimeTag = 'Comment',
      TumbleweedTimeTotal = 'Special',
      TumbleweedTimeDay = 'Title',
      TumbleweedTimeDayTotal = 'Comment',
      TumbleweedTimeTime = 'Number',
      TumbleweedTimeClipped = 'Comment',
      TumbleweedTimeTags = 'Normal',
      TumbleweedTimeAnnotation = 'Comment',
      TumbleweedTimeDuration = 'Comment',
      TumbleweedTimeActive = 'DiagnosticOk',
      TumbleweedTimeGap = 'NonText',
      TumbleweedTimeEmpty = 'Comment',
      TumbleweedTimeError = 'DiagnosticError',
      TumbleweedTimeHelpKey = 'Special',
   }
   for group, link in pairs(links) do
      vim.api.nvim_set_hl(0, group, { link = link, default = true })
   end
   vim.schedule(function()
      local get = function(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
      vim.api.nvim_set_hl(0, 'TumbleweedTimeStatusLong', {
         fg = get('DiagnosticWarn').fg, bg = get('MiniStatuslineFileinfo').bg, bold = true,
      })
   end)
end

local PASSTHROUGH = { stop = true, continue = true, cancel = true, track = true, undo = true }
local CHARTS = { day = true, week = true, month = true }

function M.command(args, mods)
   local cli = require('tumbleweed.time.cli')
   local actions = require('tumbleweed.time.actions')
   local words = cli.split(args)
   local sub = words[1]
   if sub == 'start' then
      if #words == 1 then
         return actions.start_new()
      end
      return actions.start(vim.list_slice(words, 2), { notify = true })
   elseif PASSTHROUGH[sub] then
      return actions.sequence({ words }, { notify = true })
   elseif sub == 'chart' then
      local kind = CHARTS[words[2]] and words[2] or 'week'
      local rest = vim.list_slice(words, CHARTS[words[2]] and 3 or 2)
      return require('tumbleweed.time.view').chart(kind, rest, mods)
   end
   local range = require('tumbleweed.time.range')
   local r, tags = range.parse(words)
   r = r or range.parse({ require('tumbleweed').config.time.range })
   require('tumbleweed.time.view').open(r, tags, mods)
end

-- Completion -------------------------------------------------------------------

local function matching(list, lead)
   return vim.tbl_filter(function(v) return vim.startswith(v, lead) end, list)
end

local function quoted_tags()
   local cli = require('tumbleweed.time.cli')
   return vim.tbl_map(cli.quote, cli.tags())
end

local function words_before(line, pos, lead)
   local words = vim.split(line:sub(1, pos), '%s+', { trimempty = true })
   if lead ~= '' then
      table.remove(words)
   end
   return words
end

-- Tags, for the tag prompts.
function M.complete_tags(lead)
   return matching(quoted_tags(), lead)
end

-- A range then tags, for the view's / prompt.
function M.complete_view(lead, line, pos)
   if #words_before(line, pos, lead) == 0 then
      return vim.list_extend(matching(require('tumbleweed.time.range').WORDS, lead), matching(quoted_tags(), lead))
   end
   return matching(quoted_tags(), lead)
end

local SUBS = { 'start', 'stop', 'continue', 'cancel', 'track', 'undo', 'chart' }

function M.complete(lead, line, pos)
   local words = words_before(line, pos, lead)
   table.remove(words, 1)
   local ranges = require('tumbleweed.time.range').WORDS
   if #words == 0 then
      return vim.list_extend(matching(vim.list_extend(vim.deepcopy(SUBS), ranges), lead), matching(quoted_tags(), lead))
   end
   if words[1] == 'chart' and #words == 1 then
      return matching(vim.list_extend({ 'day', 'week', 'month' }, vim.tbl_map(function(w) return ':' .. w end, ranges)), lead)
   end
   return matching(quoted_tags(), lead)
end

return M
