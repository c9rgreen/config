-- tumbleweed.time.status — what is being tracked, for the statusline.
--
-- section() returns the time tracked today and the tags of the open
-- interval, or '' when nothing is tracked. It never runs timew itself:
-- today's intervals are read once, then again whenever the data changes
-- (from Neovim, the shell or the Taskwarrior hook) or the day turns over,
-- and a one-minute timer redraws so the time ticks. Once the open interval
-- passes the `long` limit the section turns to a warning colour and one
-- notification asks whether it should still be open, since a forgotten stop
-- is the easiest way to lose a day of tracking.

local cli = require('tumbleweed.time.cli')

local M = {}

-- `closed` is the time today's closed intervals cover, and `day` the start
-- of the day it was summed for.
local state = { started = false, active = nil, closed = 0, day = nil, warned = nil }

-- Local midnight at the start of today.
local function today()
   local t = os.date('*t')
   t.hour, t.min, t.sec = 0, 0, 0
   return os.time(t)
end

local function check_long()
   local iv = state.active
   local long = require('tumbleweed').config.time.long
   if not iv or not long or os.time() - iv.from < long or state.warned == iv.start then
      return
   end
   state.warned = iv.start
   local tags = cli.format_tags(iv.tags)
   vim.notify(('Tracking %s for %s. Still going?'):format(tags ~= '' and tags or 'time', cli.duration(os.time() - iv.from)),
      vim.log.levels.WARN, { title = 'timew' })
end

function M.refresh()
   local day = today()
   cli.export({ ':day' }, function(list)
      local active, closed = nil, 0
      for _, iv in ipairs(list or {}) do
         if not iv.to then
            active = iv
         elseif iv.from then
            -- An interval from before midnight counts only its part in today.
            closed = closed + math.max(0, iv.to - math.max(iv.from, day))
         end
      end
      state.active, state.closed, state.day = active, closed, day
      check_long()
      vim.cmd.redrawstatus({ bang = true })
   end)
end

-- Seconds tracked today, the open interval included.
local function total()
   local iv = state.active
   return state.closed + (iv and math.max(0, os.time() - math.max(iv.from, state.day)) or 0)
end

function M.start()
   if state.started then
      return
   end
   state.started = true
   -- Without Timewarrior there is nothing to show, and running it would raise.
   if vim.fn.executable('timew') ~= 1 then
      return
   end
   cli.subscribe(M.refresh)
   local timer = vim.uv.new_timer()
   timer:start(60000, 60000, vim.schedule_wrap(function()
      if state.day and today() ~= state.day then
         M.refresh()
      elseif state.active then
         check_long()
         vim.cmd.redrawstatus({ bang = true })
      end
   end))
   vim.api.nvim_create_autocmd('FocusGained', {
      group = vim.api.nvim_create_augroup('tumbleweed.time.status', { clear = true }),
      callback = M.refresh,
   })
   M.refresh()
end

-- The open interval, or nil.
function M.active()
   M.start()
   return state.active
end

-- Statusline text: the time tracked today, then the open interval's tags.
-- `opts.max` caps the tags' width (default 30), and with
-- `opts.trunc_width` a window narrower than that shows the time alone. A
-- long interval is wrapped in TumbleweedTimeStatusLong, then `opts.hl` (the group
-- the section sits in) is restored.
function M.section(opts)
   opts = opts or {}
   local iv = M.active()
   if not iv then
      return ''
   end
   local config = require('tumbleweed').config.time
   local worked = total()
   local icon = type(config.icon) == 'function' and config.icon(worked) or config.icon
   local text = icon .. ' ' .. cli.duration(worked)
   local narrow
   if opts.trunc_width then
      local width = vim.o.laststatus == 3 and vim.o.columns or vim.api.nvim_win_get_width(0)
      narrow = width < opts.trunc_width
   end
   if not narrow and #iv.tags > 0 then
      local tags = table.concat(iv.tags, ' ')
      local max = opts.max or 30
      if vim.fn.strchars(tags) > max then
         tags = vim.fn.strcharpart(tags, 0, max - 1) .. '…'
      end
      text = text .. ' ' .. tags:gsub('%%', '%%%%')
   end
   if config.long and os.time() - iv.from >= config.long then
      return '%#TumbleweedTimeStatusLong#' .. text .. (opts.hl and ('%#' .. opts.hl .. '#') or '%*')
   end
   return text
end

return M
