-- tumbleweed.task.calendar — pick a date from a month in a float.
--
-- Six weeks are always shown, so the float keeps its size from month to
-- month. Days with pending tasks due are marked, and the border names the
-- selected day and counts what is due on it. The cursor is the selection:
-- it is put on the day, and the keys move the day, not the cursor.
--
-- Weeks and dates follow ISO 8601: weeks start on Monday and are numbered,
-- week 1 being the one with the year's first Thursday.
--
-- Days are { year, month, day } tables. Dates are worked out at noon, which
-- keeps DST shifts from moving them.

local cli = require('tumbleweed.task.cli')
local input = require('tumbleweed.task.input')

local M = {}

local ns = vim.api.nvim_create_namespace('tumbleweed.task.calendar')
local CELL = 4
local GUTTER = 5 -- the week numbers
local WIDTH = GUTTER + 7 * CELL + 1
local HEADER = (' '):rep(GUTTER) .. ' Mo  Tu  We  Th  Fr  Sa  Su '

-- Days -------------------------------------------------------------------------

local function time(d) return os.time({ year = d.year, month = d.month, day = d.day, hour = 12 }) end

local function day_of(t)
   local d = os.date('*t', t)
   return { year = d.year, month = d.month, day = d.day }
end

function M.add_days(d, n) return day_of(time({ year = d.year, month = d.month, day = d.day + n })) end

-- The same day `n` months on, or the last one of a shorter month.
function M.add_months(d, n)
   local first = day_of(time({ year = d.year, month = d.month + n, day = 1 }))
   local last = day_of(time({ year = first.year, month = first.month + 1, day = 0 })).day
   first.day = math.min(d.day, last)
   return first
end

local function same(a, b) return a.year == b.year and a.month == b.month and a.day == b.day end

local function key(d) return ('%04d-%02d-%02d'):format(d.year, d.month, d.day) end

-- How far into its week a day is, from 0 for Monday to 6 for Sunday.
local function weekday(d) return (os.date('*t', time(d)).wday - 2) % 7 end

-- The ISO week number of a day. Around New Year it can belong to the
-- neighbouring year.
function M.week(d) return tonumber(os.date('%V', time(d))) end

-- The first day of the six weeks shown for the month of `d`.
function M.first(d)
   local first = { year = d.year, month = d.month, day = 1 }
   return M.add_days(first, -weekday(first))
end

-- A picked day as Taskwarrior input. The time of day `at` (epoch) had is
-- kept. Without one, a due date is the end of the day, since a date alone is
-- midnight at its start and overdue at once; other dates are the date alone.
-- Returns the text and the epoch it means.
function M.text(day, at, due)
   local t = at and os.date('*t', at) or { hour = due and 23 or 0, min = due and 59 or 0, sec = due and 59 or 0 }
   local epoch = os.time({
      year = day.year, month = day.month, day = day.day, hour = t.hour, min = t.min, sec = t.sec,
   })
   return os.date(t.hour == 0 and t.min == 0 and '%Y-%m-%d' or '%Y-%m-%dT%H:%M', epoch), epoch
end

-- Drawing ----------------------------------------------------------------------

local function draw(s)
   if not vim.api.nvim_win_is_valid(s.win) then
      return
   end
   local first, today = M.first(s.day), day_of(os.time())
   local lines, marks = { HEADER }, {}
   for week = 0, 5 do
      local cells = {}
      for i = 0, 6 do
         local d = M.add_days(first, week * 7 + i)
         cells[i + 1] = (' %2d '):format(d.day)
         local hl = {}
         if d.month ~= s.day.month then
            hl[1] = 'TumbleweedTaskCalendarOther'
         elseif i >= 5 then
            hl[1] = 'TumbleweedTaskCalendarWeekend'
         end
         if s.due[key(d)] then
            hl[#hl + 1] = 'TumbleweedTaskCalendarDue'
         end
         if same(d, today) then
            hl[#hl + 1] = 'TumbleweedTaskCalendarToday'
         end
         if same(d, s.day) then
            hl[#hl + 1] = 'TumbleweedTaskCalendarSelected'
         end
         if #hl > 0 then
            marks[#marks + 1] = { week + 1, GUTTER + i * CELL, hl }
         end
      end
      lines[week + 2] = (' W%02d '):format(M.week(M.add_days(first, week * 7))) .. table.concat(cells)
   end
   vim.bo[s.buf].modifiable = true
   vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
   vim.bo[s.buf].modifiable = false
   vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
   vim.api.nvim_buf_set_extmark(s.buf, ns, 0, 0, { end_col = #lines[1], hl_group = 'TumbleweedTaskCalendarHeader' })
   for row = 1, 6 do
      vim.api.nvim_buf_set_extmark(s.buf, ns, row, 0, { end_col = GUTTER, hl_group = 'TumbleweedTaskCalendarWeek' })
   end
   for _, m in ipairs(marks) do
      for i, hl in ipairs(m[3]) do
         vim.api.nvim_buf_set_extmark(s.buf, ns, m[1], m[2], { end_col = m[2] + CELL, hl_group = hl, priority = 100 + i })
      end
   end

   local at = math.floor((time(s.day) - time(first)) / 86400 + 0.5)
   vim.api.nvim_win_set_cursor(s.win, { math.floor(at / 7) + 2, GUTTER + at % 7 * CELL + 2 })
   local count = s.due[key(s.day)]
   local text = os.date('%a %Y-%m-%d', time(s.day))
   local distance = same(s.day, today) and '(today)'
      or input.date_text(os.time({ year = s.day.year, month = s.day.month, day = s.day.day, hour = 0 })):match('%(.*%)')
   if distance then
      text = text .. ' ' .. distance
   end
   vim.api.nvim_win_set_config(s.win, {
      title = (' %s%s '):format(s.title and (s.title .. ' · ') or '', os.date('%Y-%m', time(s.day))),
      title_pos = 'center',
      footer = (' %s%s '):format(text, count and (' · %d due'):format(count) or ''),
      footer_pos = 'center',
   })
end

-- Picking ----------------------------------------------------------------------

-- Show the calendar at the cursor, on the day of `opts.at` (epoch) or today,
-- titled `opts.title`. Calls `opts.cb(day)` once it is closed, with nil when
-- nothing was picked.
function M.open(opts)
   local s = { day = day_of(opts.at or os.time()), title = opts.title, due = {} }
   local origin = vim.api.nvim_get_current_win()
   s.buf = vim.api.nvim_create_buf(false, true)
   vim.bo[s.buf].bufhidden = 'wipe'
   s.win = vim.api.nvim_open_win(s.buf, true, {
      relative = 'cursor', row = 1, col = 0, width = WIDTH, height = 7, style = 'minimal', border = 'rounded',
      -- Above the float it was opened from.
      zindex = 60,
   })
   vim.bo[s.buf].filetype = 'tumbleweed-calendar'
   vim.b[s.buf].miniindentscope_disable = true
   local wo = vim.wo[s.win][0]
   wo.winhighlight, wo.wrap, wo.virtualedit = 'NormalFloat:Normal', false, 'none'

   local done = false
   local function finish(day)
      if done then
         return
      end
      done = true
      if vim.api.nvim_win_is_valid(s.win) then
         vim.api.nvim_win_close(s.win, true)
      end
      if day and vim.api.nvim_win_is_valid(origin) then
         vim.api.nvim_set_current_win(origin)
      end
      opts.cb(day)
   end

   local function map(lhs, fn, desc)
      vim.keymap.set('n', lhs, fn, { buffer = s.buf, desc = desc, nowait = true })
   end
   local function go(step, n)
      return function()
         s.day = step(s.day, n * vim.v.count1)
         draw(s)
      end
   end
   for lhs, move in pairs({
      h = { M.add_days, -1, 'Previous day' }, ['<Left>'] = { M.add_days, -1, 'Previous day' },
      l = { M.add_days, 1, 'Next day' }, ['<Right>'] = { M.add_days, 1, 'Next day' },
      k = { M.add_days, -7, 'Previous week' }, ['<Up>'] = { M.add_days, -7, 'Previous week' },
      j = { M.add_days, 7, 'Next week' }, ['<Down>'] = { M.add_days, 7, 'Next week' },
      ['['] = { M.add_months, -1, 'Previous month' }, [']'] = { M.add_months, 1, 'Next month' },
      ['{'] = { M.add_months, -12, 'Previous year' }, ['}'] = { M.add_months, 12, 'Next year' },
   }) do
      map(lhs, go(move[1], move[2]), move[3])
   end
   map('0', function()
      s.day = M.add_days(s.day, -weekday(s.day))
      draw(s)
   end, 'Start of the week')
   map('$', function()
      s.day = M.add_days(s.day, 6 - weekday(s.day))
      draw(s)
   end, 'End of the week')
   map('t', function()
      s.day = day_of(os.time())
      draw(s)
   end, 'Today')
   map('<CR>', function() finish(s.day) end, 'Pick this day')
   for _, lhs in ipairs({ 'q', '<Esc>', '<C-c>' }) do
      map(lhs, function() finish(nil) end, 'Cancel')
   end
   -- A click selects, and a second one picks.
   local function clicked()
      local pos = vim.fn.getmousepos()
      if pos.winid ~= s.win or pos.line < 2 or pos.column < 1 then
         return false
      end
      -- A click on a week number selects its Monday.
      local column = math.max(0, math.min(math.floor((pos.column - 1 - GUTTER) / CELL), 6))
      s.day = M.add_days(M.first(s.day), (pos.line - 2) * 7 + column)
      draw(s)
      return true
   end
   map('<LeftMouse>', function()
      if not clicked() and vim.fn.getmousepos().winid ~= s.win then
         finish(nil)
      end
   end, 'Select')
   map('<2-LeftMouse>', function()
      -- The first click may have turned the month, so the day stays put.
      if vim.fn.getmousepos().winid == s.win and vim.fn.getmousepos().line >= 2 then
         finish(s.day)
      end
   end, 'Pick')
   vim.api.nvim_create_autocmd('WinLeave', {
      buffer = s.buf, once = true, callback = function() vim.schedule(function() finish(nil) end) end,
   })

   draw(s)
   cli.export({ 'status:pending', 'due.any:' }, nil, function(tasks)
      for _, t in ipairs(tasks or {}) do
         local at = cli.epoch(t.due)
         if at then
            local k = key(day_of(at))
            s.due[k] = (s.due[k] or 0) + 1
         end
      end
      if not done then
         draw(s)
      end
   end)
end

return M
