-- tumbleweed — Taskwarrior and Timewarrior in Neovim.
--
-- :Task   reports, a task form, a picker, capture and printing
--         (tumbleweed.task)
-- :Timew  intervals, a tag-set picker, charts and a statusline section
--         (tumbleweed.time)
--
-- The two halves share this configuration and little else: the time side
-- reuses the task side's date and argument parsing, and Enter on an interval
-- opens the task it was tracked for. Taskwarrior's on-modify hook, not this
-- plugin, is what starts tracking when a task starts.

local M = {}

M.config = {
   task = {
      -- Report for a bare :Task, and for the picker.
      report = 'next',
      picker_report = 'next',
      -- Draw the report window bar in powerline style: blocks joined by
      -- wedges, which need a font with the powerline glyphs.
      powerline = true,
      -- Rows in the bottom panel, the quickfix list's default.
      panel_height = 10,
      -- Refresh open reports when something else writes the task database or
      -- switches context.
      watch = true,
      -- Sync with the server every `sync_interval` seconds, quietly unless it
      -- starts failing.
      auto_sync = true,
      sync_interval = 5 * 60,
      -- :Task print: a Typst paper name, and a command to send the PDF to,
      -- its path appended, such as { 'lp' } (nil opens it in the default
      -- viewer instead).
      print = { paper = 'us-letter', command = nil },
      -- The capture float for new tasks: its width, and whether it stays
      -- open after an add for the next task.
      capture = { width = 72, keep_open = true },
      -- A path, or a function returning one (nil leaves TASKRC alone).
      taskrc = function()
         if vim.env.TASKRC then
            return vim.env.TASKRC
         end
         local path = vim.fn.expand('~/.config/task/taskrc.' .. vim.o.background)
         if vim.uv.fs_stat(path) then
            return path
         end
      end,
      -- Where switching context writes `context=`: a path, or a function
      -- returning one (nil writes to the taskrc, as `task context` does).
      context_taskrc = function()
         local path = vim.fn.expand('~/.config/task/contexts.rc')
         if vim.uv.fs_stat(path) then
            return path
         end
      end,
   },
   time = {
      -- Range for a bare :Timew, as :Timew takes it.
      range = 'day',
      -- Database directory; nil finds it the way timew does.
      db = nil,
      -- Refresh views and the statusline when anything else writes the data.
      watch = true,
      -- Seconds after which the open interval is flagged (nil never).
      long = 4 * 3600,
      -- What + and - lengthen and shorten by.
      step = '15min',
      -- Gaps shorter than this many seconds get no line in the view.
      gap = 5 * 60,
      -- Enter on an interval opens the task its tags came from.
      taskwarrior = true,
      -- How far back the picker looks for tag sets.
      pick_days = 30,
      -- Statusline icon, or a function from seconds tracked today to one. The
      -- default is a clock face whose hand moves every five minutes.
      icon = function(elapsed)
         local tick = math.floor(elapsed / 300) % 12
         -- Nerd Font md-clock_time_one_outline..twelve, from twelve o'clock.
         return vim.fn.nr2char(tick == 0 and 0xf1456 or 0xf144a + tick)
      end,
   },
}

function M.setup(opts)
   M.config = vim.tbl_deep_extend('force', M.config, opts or {})
   require('tumbleweed.task').auto_sync()
end

function M.highlights()
   require('tumbleweed.task').highlights()
   require('tumbleweed.time').highlights()
end

return M
