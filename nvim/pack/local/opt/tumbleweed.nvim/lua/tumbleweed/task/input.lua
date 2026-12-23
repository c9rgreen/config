-- tumbleweed.task.input — what the floats tasks are typed in share: dates
-- resolved by Taskwarrior, name matching, and completion as you type.

local cli = require('tumbleweed.task.cli')

local M = {}

M.DATES = { 'due', 'scheduled', 'wait', 'until', 'start', 'end', 'entry' }
M.IS_DATE = {}
for _, name in ipairs(M.DATES) do
   M.IS_DATE[name] = true
end

-- Dates ------------------------------------------------------------------------

-- Fri Dec 25 (1d), with the time unless it is midnight and the year unless
-- it is this one.
function M.date_text(t)
   local text = os.date('%a %b ', t) .. tonumber(os.date('%d', t))
   if os.date('%Y', t) ~= os.date('%Y') then
      text = text .. os.date(', %Y', t)
   end
   if os.date('%H:%M', t) ~= '00:00' then
      text = text .. os.date(' %H:%M', t)
   end
   return ('%s (%s)'):format(text, cli.relative(os.date('!%Y%m%dT%H%M%SZ', t)))
end

-- What a date value means, from `task calc`, as `cb(epoch)`, or `cb(nil)`
-- when it is not a date, or `cb(nil, true)` when Taskwarrior could not say
-- (a locked database). A duration (2d) is a time from now, which calc has
-- to be told and `task add` assumes.
function M.resolve_date(value, cb)
   local function calc(expr, again)
      cli.run({ 'calc', expr }, function(res)
         local out = vim.trim(res.stdout or '')
         if res.code ~= 0 or out == '' then
            return cb(nil, true)
         end
         local y, mo, d, h, mi, s = out:match('^(%d+)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)$')
         if y then
            return cb(os.time({
               year = tonumber(y), month = tonumber(mo), day = tonumber(d),
               hour = tonumber(h), min = tonumber(mi), sec = tonumber(s),
            }))
         end
         if again and out:match('^%-?P') then
            return calc('now+' .. value, false)
         end
         cb(nil)
      end)
   end
   calc(value, true)
end

-- The meaning of the dates in a float. `known[value]` is { at = epoch },
-- { bad = true } for a value that is not a date, or {} while Taskwarrior is
-- being asked. `ask(fn)` asks about the values `fn()` returns that are not
-- known yet, once typing pauses, and calls `on_change` with each answer.
function M.dates(on_change)
   local d = { known = {} }
   local timer = vim.uv.new_timer()
   function d.ask(fn)
      timer:stop()
      timer:start(150, 0, vim.schedule_wrap(function()
         if not timer then
            return
         end
         for _, value in ipairs(fn()) do
            if value ~= '' and not d.known[value] then
               d.known[value] = {}
               M.resolve_date(value, function(at, failed)
                  d.known[value] = at and { at = at } or not failed and { bad = true } or nil
                  on_change()
               end)
            end
         end
      end))
   end
   function d.close()
      if timer then
         timer:stop()
         timer:close()
         timer = nil
      end
   end
   return d
end

-- Completion -------------------------------------------------------------------

-- The names that match what was typed, whatever its case: those starting
-- with it, then those with a part starting with it ("site" in "work.site"),
-- then, unless `strict`, those with it anywhere.
function M.matching(names, typed, strict)
   typed = typed:lower()
   local ranks = { {}, {}, {} }
   for _, name in ipairs(names) do
      local lower = name:lower()
      local at = lower:find(typed, 1, true)
      local rank = at == 1 and 1 or at and 3
      while at and rank == 3 do
         if lower:sub(at - 1, at - 1):match('[%s%p]') then
            rank = 2
         end
         at = lower:find(typed, at + 1, true)
      end
      if rank and not (strict and rank == 3) then
         table.insert(ranks[rank], name)
      end
   end
   return vim.iter(ranks):flatten():totable()
end

-- Complete in `buf` as it is typed in. `opts.candidates(before, after)`
-- takes the line around the cursor and returns the candidates and the byte
-- the text they replace starts at (0-based). `opts.changed()` runs after
-- every edit. Tab moves through the popup and accepts an only candidate;
-- without a popup, Tab and S-Tab do `opts.tab` and `opts.s_tab`, given a
-- function that opens it.
function M.attach(buf, group, opts)
   -- fuzzy and nosort keep Neovim from narrowing or reordering the matches,
   -- which need not start with what was typed.
   vim.bo[buf].completeopt = 'menuone,noselect,fuzzy,nosort'
   vim.b[buf].minicompletion_disable = true
   vim.b[buf].miniindentscope_disable = true

   -- The line number and text before the cursor last completed. The popup
   -- does not come back for the same text once it has been closed.
   local typed
   local function text()
      return vim.fn.line('.') .. ':' .. vim.api.nvim_get_current_line():sub(1, vim.fn.col('.') - 1)
   end
   local function complete()
      local col, line = vim.fn.col('.') - 1, vim.api.nvim_get_current_line()
      typed = text()
      local items, from = opts.candidates(line:sub(1, col), line:sub(col + 1))
      if #items > 0 or vim.fn.pumvisible() == 1 then
         vim.fn.complete(from + 1, items)
      end
   end

   vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'TextChangedP' }, {
      group = group, buffer = buf,
      callback = function(ev)
         opts.changed()
         -- Typing on with the popup open may need other candidates, as when
         -- "due" becomes "due:", unless one of them is selected.
         local typing = ev.event == 'TextChangedI'
            or ev.event == 'TextChangedP' and vim.fn.complete_info({ 'selected' }).selected == -1
         if typing and text() ~= typed then
            complete()
         end
      end,
   })

   local function feed(keys) vim.api.nvim_feedkeys(vim.keycode(keys), 'n', false) end
   local function map(lhs, fn, desc)
      vim.keymap.set('i', lhs, fn, { buffer = buf, desc = desc, nowait = true })
   end
   map('<Tab>', function()
      if vim.fn.pumvisible() == 0 then
         return opts.tab(complete)
      end
      feed(#vim.fn.complete_info({ 'items' }).items == 1 and '<C-n><C-y>' or '<C-n>')
   end, 'Complete')
   map('<S-Tab>', function()
      if vim.fn.pumvisible() == 1 then
         feed('<C-p>')
      elseif opts.s_tab then
         opts.s_tab()
      end
   end, 'Previous candidate')
   map('<C-n>', function()
      if vim.fn.pumvisible() == 1 then
         return feed('<C-n>')
      end
      complete()
   end, 'Complete')
end

-- Pick a date for `buf` with the calendar on <C-d>. `opts.target(col)` returns
-- what to change, given the byte the cursor is at: a table with the
-- attribute's `name` and the `value` it has now, or nil for nowhere.
-- `opts.set(target, text)` puts the new value in and returns the byte after
-- it. Insert mode is left meanwhile and resumed there.
function M.attach_calendar(buf, s, opts)
   -- `insert` is the cursor when coming from Insert mode, which unlike
   -- Normal mode can be past the end of the line.
   local function pick(insert)
      local target = opts.target((insert or vim.api.nvim_win_get_cursor(0))[2])
      if not target then
         return
      end
      local calendar = require('tumbleweed.task.calendar')
      local known = s.dates.known[target.value]
      local at = known and known.at
      -- The float must not take the calendar for the user leaving it.
      s.picking = true
      calendar.open({
         title = target.name,
         at = at,
         cb = function(day)
            s.picking = false
            if not vim.api.nvim_buf_is_valid(buf) or vim.api.nvim_get_current_buf() ~= buf then
               return
            end
            local col
            if day then
               local text, epoch = calendar.text(day, at, target.name == 'due')
               s.dates.known[text] = { at = epoch }
               col = opts.set(target, text)
            end
            local row = vim.api.nvim_win_get_cursor(0)[1]
            local length = #vim.api.nvim_get_current_line()
            col = col or insert and insert[1] == row and insert[2] or length
            if day or insert then
               vim.api.nvim_win_set_cursor(0, { row, math.min(col, length) })
            end
            if insert then
               vim.cmd(col >= length and 'startinsert!' or 'startinsert')
            end
         end,
      })
   end
   vim.keymap.set('n', '<C-d>', function() pick() end, { buffer = buf, desc = 'Pick a date', nowait = true })
   -- The popup and Insert mode end first, while the float is still current.
   vim.keymap.set('i', '<C-d>', function()
      if vim.fn.pumvisible() == 1 then
         vim.api.nvim_feedkeys(vim.keycode('<C-e>'), 'n', false)
      end
      vim.schedule(function()
         local cursor = vim.api.nvim_win_get_cursor(0)
         vim.cmd.stopinsert()
         vim.schedule(function()
            if vim.api.nvim_get_current_buf() == buf then
               pick(cursor)
            end
         end)
      end)
   end, { buffer = buf, desc = 'Pick a date', nowait = true })
end

return M
