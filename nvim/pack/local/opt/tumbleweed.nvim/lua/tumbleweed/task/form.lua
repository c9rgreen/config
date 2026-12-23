-- tumbleweed.task.form — one task as a form, edited in place.
--
-- The first line is the description. Below it is a line per attribute, the
-- tags, the annotations, and a blank line for a new annotation. The labels
-- are drawn beside the text and are not part of it, so cc, D and A work on
-- the value alone. Each line is tied to its field by an extmark, which
-- follows it through edits: a deleted line empties its field (and undo brings
-- both back), and a line that belongs to no field is a new annotation.
--
-- Saving compares the form with the task it was opened from and runs one
-- `task modify` with what changed, so a change made elsewhere to another
-- field survives. An annotation is keyed by its text, so an edited one is
-- removed and added again, dated now.

local cli = require('tumbleweed.task.cli')
local input = require('tumbleweed.task.input')
local actions = require('tumbleweed.task.actions')

local M = {}

local ns = vim.api.nvim_create_namespace('tumbleweed.task.form')
local ns_draw = vim.api.nvim_create_namespace('tumbleweed.task.form.draw')

-- Always shown, in this order; other attributes that can be set only when
-- the task has them.
local FIELDS = { 'project', 'priority', 'tags', 'due', 'scheduled', 'wait', 'until', 'recur' }
local WIDTH = 76

-- Open forms by task UUID: task, buf, win, fields (each with its name,
-- extmark id and value as opened, `note` for annotations), dates, error.
local open = {}

local function alive(s)
   return open[s.task.uuid] == s and vim.api.nvim_buf_is_valid(s.buf) and vim.api.nvim_win_is_valid(s.win)
end

local function one_line(text) return (text:gsub('%s*[\r\n]+%s*', ' ')) end

-- The fields of a task: { name, value, note }, in the order they are shown.
function M.fields(t, udas)
   local out = { { name = 'description', value = one_line(t.description) } }
   local names = vim.list_extend({}, FIELDS)
   for _, name in ipairs(udas) do
      if t[name] ~= nil and not vim.tbl_contains(names, name) then
         names[#names + 1] = name
      end
   end
   for _, name in ipairs(names) do
      local value = t[name]
      if name == 'tags' then
         value = table.concat(value or {}, ' ')
      elseif value == nil then
         value = ''
      else
         value = one_line(cli.iso(tostring(value)) or tostring(value))
      end
      out[#out + 1] = { name = name, value = value }
   end
   for _, a in ipairs(t.annotations or {}) do
      out[#out + 1] = { name = 'note', value = one_line(a.description), note = a }
   end
   return out
end

-- The commands that turn the task into what the form says. `fields` are as
-- M.fields gives them, each with its text `now`; `notes` are the lines that
-- belong to none. Returns nil and a message when the form cannot be saved.
function M.changes(t, fields, notes)
   local modify, before, after = {}, {}, {}
   for _, f in ipairs(fields) do
      local now = vim.trim(f.now)
      if f.name == 'description' and now == '' then
         return nil, 'A task needs a description'
      end
      if now == vim.trim(f.value) then
         -- Unchanged.
      elseif f.note then
         before[#before + 1] = { t.uuid, 'denotate', '--', f.note.description }
         if now ~= '' then
            after[#after + 1] = { t.uuid, 'annotate', '--', now }
         end
      elseif f.name == 'tags' then
         local had, has = {}, {}
         for _, tag in ipairs(t.tags or {}) do
            had[tag] = true
         end
         for tag in now:gmatch('[^%s,]+') do
            tag = tag:gsub('^%+', '')
            if not has[tag] and not had[tag] then
               modify[#modify + 1] = '+' .. tag
            end
            has[tag] = true
         end
         for _, tag in ipairs(t.tags or {}) do
            if not has[tag] then
               modify[#modify + 1] = '-' .. tag
            end
         end
      else
         -- H, M and L are the priorities; h is a slip.
         if f.name == 'priority' and #now == 1 then
            now = now:upper()
         end
         modify[#modify + 1] = f.name .. ':' .. now
      end
   end
   for _, note in ipairs(notes) do
      if vim.trim(note) ~= '' then
         after[#after + 1] = { t.uuid, 'annotate', '--', vim.trim(note) }
      end
   end
   local cmds = {}
   if #modify > 0 then
      cmds[1] = vim.list_extend({ t.uuid, 'modify' }, modify)
   end
   vim.list_extend(cmds, before)
   return vim.list_extend(cmds, after)
end

-- What each line is: the field on every row (0-based) that has one. Fields
-- whose line was deleted, or joined to another's, are on no row.
local function rows(s)
   local by_row = {}
   for _, f in ipairs(s.fields) do
      local mark = vim.api.nvim_buf_get_extmark_by_id(s.buf, ns, f.id, { details = true })
      if mark[1] and not mark[3].invalid and not by_row[mark[1]] then
         by_row[mark[1]] = f
      end
   end
   return by_row
end

local function changes(s)
   local by_row, notes = rows(s), {}
   for _, f in ipairs(s.fields) do
      f.now = ''
   end
   for i, line in ipairs(vim.api.nvim_buf_get_lines(s.buf, 0, -1, false)) do
      if by_row[i - 1] then
         by_row[i - 1].now = line
      else
         notes[#notes + 1] = line
      end
   end
   return M.changes(s.task, s.fields, notes)
end

local function changed(s)
   local cmds = changes(s)
   return not cmds or #cmds > 0
end

-- Drawing ----------------------------------------------------------------------

-- What the task has that the form does not edit.
local function facts(t)
   local out = { t.start and 'started' or t.status }
   local function date(label, value)
      local at = cli.epoch(value)
      if at then
         out[#out + 1] = label .. ' ' .. input.date_text(at)
      end
   end
   date('added', t.entry)
   date('ended', t['end'])
   if t.depends and #t.depends > 0 then
      out[#out + 1] = 'depends on ' .. #t.depends
   end
   if t.urgency then
      out[#out + 1] = ('urgency %.1f'):format(t.urgency)
   end
   return table.concat(out, ' · ')
end

local function layout(s, height)
   local width = math.max(math.min(WIDTH, vim.o.columns - 4), 10)
   return {
      relative = 'editor',
      width = width,
      height = math.max(math.min(height, vim.o.lines - 6), 1),
      row = math.max(math.floor((vim.o.lines - height) / 2) - 2, 0),
      col = math.max(math.floor((vim.o.columns - width) / 2) - 1, 0),
      style = 'minimal',
      border = 'rounded',
      title = (s.task.id or 0) ~= 0 and (' Task ' .. s.task.id .. ' ') or ' Task ',
      title_pos = 'center',
   }
end

local function draw(s)
   if not alive(s) then
      return
   end
   vim.api.nvim_buf_clear_namespace(s.buf, ns_draw, 0, -1)
   local pad = 0
   for _, f in ipairs(s.fields) do
      if f.name ~= 'description' then
         pad = math.max(pad, #f.name)
      end
   end
   pad = math.max(pad, #'2026-12-25')

   local by_row = rows(s)
   local lines = vim.api.nvim_buf_get_lines(s.buf, 0, -1, false)
   for i, line in ipairs(lines) do
      local row, f = i - 1, by_row[i - 1]
      local value, hl, date = vim.trim(line), nil, nil
      if f and f.name == 'description' then
         hl = 'TumbleweedTaskProject'
         vim.api.nvim_buf_set_extmark(s.buf, ns_draw, row, 0, { virt_lines = { { { '' } } } })
      else
         local label = f and f.name or 'note'
         if f and f.note then
            local at = cli.epoch(f.note.entry)
            label = at and os.date('%Y-%m-%d', at) or label
         end
         vim.api.nvim_buf_set_extmark(s.buf, ns_draw, row, 0, {
            virt_text = { { (' '):rep(pad - #label) .. label .. '  ', 'TumbleweedTaskCaptureHint' } },
            virt_text_pos = 'inline',
            right_gravity = false,
         })
         if not f or f.note then
            hl = nil
         elseif f.name == 'priority' then
            local p = value:upper()
            hl = p:match('^[HML]$') and 'TumbleweedTaskPriority' .. p or nil
         elseif f.name == 'tags' then
            hl = 'TumbleweedTaskCaptureTag'
         elseif s.dates.known[value] and (input.IS_DATE[f.name] or f.date) then
            date = s.dates.known[value]
            hl = date.bad and 'TumbleweedTaskError' or nil
         end
      end
      if hl and #line > 0 then
         vim.api.nvim_buf_set_extmark(s.buf, ns_draw, row, 0, { end_col = #line, hl_group = hl })
      end
      if date and (date.at or date.bad) then
         vim.api.nvim_buf_set_extmark(s.buf, ns_draw, row, #line, {
            virt_text = { date.at and { '  ' .. input.date_text(date.at), 'TumbleweedTaskCaptureDate' }
               or { '  not a date', 'TumbleweedTaskError' } },
            virt_text_pos = 'inline',
         })
      end
   end

   local below = { { { '' } } }
   if s.error then
      for _, l in ipairs(vim.split(s.error, '\n', { trimempty = true })) do
         below[#below + 1] = { { l, 'TumbleweedTaskError' } }
      end
   else
      below[2] = { { facts(s.task), 'TumbleweedTaskCaptureHint' } }
   end
   vim.api.nvim_buf_set_extmark(s.buf, ns_draw, #lines - 1, 0, { virt_lines = below })
   vim.api.nvim_win_set_config(s.win, layout(s, vim.api.nvim_win_text_height(s.win, {}).all))
end

-- Fill the buffer from the task, tying each line to its field.
local function fill(s, t)
   s.task, s.error = t, nil
   s.fields = M.fields(t, cli.udas())
   local lines = {}
   for _, f in ipairs(s.fields) do
      lines[#lines + 1] = f.value
      -- Known already, and to the second, which the text is not.
      local at = type(t[f.name]) == 'string' and cli.epoch(t[f.name])
      if at then
         f.date, s.dates.known[f.value] = true, { at = at }
      end
   end
   lines[#lines + 1] = ''

   vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
   -- Undo goes back to the task as it was opened, not to an empty buffer.
   local levels = vim.bo[s.buf].undolevels
   vim.bo[s.buf].undolevels = -1
   vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
   vim.bo[s.buf].undolevels = levels
   vim.bo[s.buf].modified = false
   for i, f in ipairs(s.fields) do
      f.id = vim.api.nvim_buf_set_extmark(s.buf, ns, i - 1, 0, {
         end_row = i, end_col = 0, invalidate = true, undo_restore = true,
      })
   end
   draw(s)
end

-- Completion -------------------------------------------------------------------

-- Candidates for a field, given the text around the cursor, and where the
-- text they replace starts. Tags complete a word at a time, the rest whole.
function M.candidates(name, before, after)
   if name == 'tags' then
      local from = #before - #before:match('[^%s,]*$')
      local typed = before:sub(from + 1)
      local has = vim.split(before:sub(1, from) .. ' ' .. after, '[%s,]+', { trimempty = true })
      return vim.tbl_filter(function(tag)
         return tag ~= typed and not vim.tbl_contains(has, tag) and not vim.tbl_contains(has, '+' .. tag)
      end, input.matching(cli.all_tags(), (typed:gsub('^%+', '')))), from
   end
   local names = {}
   if name == 'project' then
      names = cli.all_projects()
   elseif name then
      -- The values :Task completes after "due:" and the like.
      names = vim.tbl_map(function(item) return item:sub(#name + 2) end,
         require('tumbleweed.task').complete(name .. ':', 'Task add ' .. name .. ':', #('Task add ' .. name .. ':')))
   end
   return vim.tbl_filter(function(v) return v ~= before end, input.matching(names, before)), 0
end

local function field_at_cursor(s)
   return rows(s)[vim.api.nvim_win_get_cursor(s.win)[1] - 1]
end

-- Keys -------------------------------------------------------------------------

local function close(s)
   if open[s.task.uuid] ~= s then
      return
   end
   open[s.task.uuid] = nil
   s.dates.close()
   if vim.fn.mode():match('^i') then
      vim.cmd.stopinsert()
   end
   if vim.api.nvim_win_is_valid(s.win) then
      vim.api.nvim_win_close(s.win, true)
   end
   if vim.api.nvim_buf_is_valid(s.buf) then
      vim.api.nvim_buf_delete(s.buf, { force = true })
   end
end

local function fetch(uuid, cb)
   cli.export({ uuid }, nil, function(tasks, err)
      if not tasks or not tasks[1] then
         return vim.notify(err or 'Task not found', vim.log.levels.ERROR, { title = 'task' })
      end
      cb(tasks[1])
   end)
end

-- Save what changed, then call `cb` if that worked. A refusal is shown in
-- the form, which stays as it is.
local function save(s, cb)
   if s.busy then
      return
   end
   local cmds, problem = changes(s)
   local function fail(message)
      s.error = message
      draw(s)
   end
   if not cmds then
      return fail(problem)
   elseif #cmds == 0 then
      vim.bo[s.buf].modified = false
      return cb()
   end
   s.busy = true
   actions.run_all(cmds, s.task.uuid, function(ok, message, done)
      s.busy = false
      if ok then
         if vim.api.nvim_buf_is_valid(s.buf) then
            vim.bo[s.buf].modified = false
         end
         return cb()
      elseif not alive(s) or done > 0 then
         -- Partly saved: the form no longer says what is left to do.
         vim.notify('Not everything was saved: ' .. message, vim.log.levels.ERROR, { title = 'task' })
         return alive(s) and fetch(s.task.uuid, function(t) fill(s, t) end)
      end
      fail(message)
   end)
end

local function submit(s)
   save(s, function() close(s) end)
end

-- Close, asking first when there is something to lose, then call `cb`.
local function leave(s, cb)
   if changed(s) then
      local answer = vim.fn.confirm('Save the changes to this task?', '&Yes\n&No\n&Cancel', 1)
      if answer == 1 then
         return save(s, function()
            close(s)
            if cb then
               cb()
            end
         end)
      elseif answer ~= 2 then
         return
      end
   end
   close(s)
   if cb then
      cb()
   end
end

-- To the end of the line `n` lines on, wrapping around.
local function move(s, n)
   local count = vim.api.nvim_buf_line_count(s.buf)
   local row = (vim.api.nvim_win_get_cursor(s.win)[1] - 1 + n) % count + 1
   vim.api.nvim_win_set_cursor(s.win, { row, #vim.api.nvim_buf_get_lines(s.buf, row - 1, row, false)[1] })
end

local function keymaps(s)
   local function map(mode, lhs, rhs, desc, expr)
      vim.keymap.set(mode, lhs, rhs, { buffer = s.buf, desc = desc, nowait = true, expr = expr })
   end
   map('n', '<CR>', function() submit(s) end, 'Save and close')
   -- The popup closes first, while the form is still there for the
   -- CompleteDone handlers of other plugins to run in.
   map('i', '<CR>', function()
      return (vim.fn.pumvisible() == 1 and '<C-y>' or '')
         .. "<Cmd>lua require('tumbleweed.task.form').submit()<CR>"
   end, 'Save and close', true)
   map('n', 'q', function() leave(s) end, 'Close')
   map('n', '<Esc>', function() leave(s) end, 'Close')
   map('n', '<Tab>', function() move(s, 1) end, 'Next field')
   map('n', '<S-Tab>', function() move(s, -1) end, 'Previous field')
   -- Joining lines would merge two fields.
   map('n', 'J', '<Nop>', 'Fields cannot be joined')
   for _, lhs in ipairs({ '<BS>', '<C-h>', '<C-w>', '<C-u>' }) do
      map('i', lhs, function() return vim.fn.col('.') == 1 and '' or lhs end, 'Delete within the field', true)
   end
   map('i', '<Del>', function()
      return vim.fn.col('.') > #vim.api.nvim_get_current_line() and '' or '<Del>'
   end, 'Delete within the field', true)
   map('n', 'gx', function()
      local url = vim.api.nvim_get_current_line():match('https?://[^%s>)]+')
      if url then
         return vim.ui.open(url)
      end
      actions.open_url(s.task)
   end, 'Open link')
   for lhs, action in pairs({
      gd = { actions.done, 'Mark done' },
      gs = { actions.toggle, 'Start or stop' },
      ge = { actions.edit, 'Edit in $EDITOR' },
   }) do
      map('n', lhs, function()
         leave(s, function()
            fetch(s.task.uuid, function(t) action[1]({ t }) end)
         end)
      end, action[2])
   end
end

-- Save the form in the current window and close it.
function M.submit()
   for _, s in pairs(open) do
      if s.win == vim.api.nvim_get_current_win() then
         return submit(s)
      end
   end
end

-- Show the form for a task as exported, or go to it if it is open.
function M.show(t)
   local s = open[t.uuid]
   if s and alive(s) then
      return vim.api.nvim_set_current_win(s.win)
   end
   local buf = vim.api.nvim_create_buf(false, true)
   s = { task = t, buf = buf, fields = {} }
   s.dates = input.dates(function() draw(s) end)
   open[t.uuid] = s
   vim.bo[buf].buftype = 'acwrite'
   vim.bo[buf].bufhidden = 'wipe'
   pcall(vim.api.nvim_buf_set_name, buf, 'tumbleweed://task/edit/' .. t.uuid)
   s.win = vim.api.nvim_open_win(buf, true, layout(s, 12))
   vim.bo[buf].filetype = 'tumbleweed-form'
   local wo = vim.wo[s.win][0]
   wo.wrap, wo.linebreak, wo.spell, wo.virtualedit = true, true, false, 'none'
   wo.winhighlight = 'NormalFloat:Normal'
   fill(s, t)
   keymaps(s)

   local group = vim.api.nvim_create_augroup('tumbleweed.task.form.' .. buf, { clear = true })
   input.attach(buf, group, {
      candidates = function(before, after)
         local f = field_at_cursor(s)
         if not f or f.note or f.name == 'description' then
            return {}, #before
         end
         return M.candidates(f.name, before, after)
      end,
      tab = function() move(s, 1) end,
      s_tab = function() move(s, -1) end,
      changed = function()
         if not alive(s) then
            return
         end
         s.error = nil
         draw(s)
         s.dates.ask(function()
            local out = {}
            if alive(s) then
               for row, f in pairs(rows(s)) do
                  if input.IS_DATE[f.name] or f.date then
                     out[#out + 1] = vim.trim(vim.api.nvim_buf_get_lines(s.buf, row, row + 1, false)[1])
                  end
               end
            end
            return out
         end)
      end,
   })
   input.attach_calendar(buf, s, {
      -- The date on this line, or else the due date.
      target = function()
         local by_row, row = rows(s), vim.api.nvim_win_get_cursor(s.win)[1] - 1
         local f = by_row[row]
         if not f or not (input.IS_DATE[f.name] or f.date) then
            for at, field in pairs(by_row) do
               if field.name == 'due' then
                  row, f = at, field
               end
            end
         end
         if not f or not (input.IS_DATE[f.name] or f.date) then
            return vim.notify('The due line was deleted; u brings it back', vim.log.levels.WARN, { title = 'task' })
         end
         local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
         vim.api.nvim_win_set_cursor(s.win, { row + 1, #line })
         return { name = f.name, value = vim.trim(line), row = row, len = #line }
      end,
      -- Within the line, so that it stays tied to its field.
      set = function(target, text)
         vim.api.nvim_buf_set_text(buf, target.row, 0, target.row, target.len, { text })
         return #text
      end,
   })
   -- :w saves and stays, showing the task as Taskwarrior now has it. It
   -- waits for the result, since :wq closes the window next.
   vim.api.nvim_create_autocmd('BufWriteCmd', {
      group = group, buffer = buf,
      callback = function()
         save(s, function() s.saved = true end)
         vim.wait(10000, function() return not s.busy end, 10)
         if s.saved then
            s.saved = nil
            fetch(s.task.uuid, function(new)
               if alive(s) and not vim.bo[s.buf].modified then
                  local cursor = vim.api.nvim_win_get_cursor(s.win)
                  fill(s, new)
                  pcall(vim.api.nvim_win_set_cursor, s.win, cursor)
               end
            end)
         end
      end,
   })
   vim.api.nvim_create_autocmd('VimResized', {
      group = group, buffer = buf, callback = function() draw(s) end,
   })
   -- Leaving puts the form away, unless that would lose something.
   vim.api.nvim_create_autocmd('WinLeave', {
      group = group, buffer = buf,
      callback = function()
         vim.schedule(function()
            if alive(s) and vim.api.nvim_get_current_win() ~= s.win and not s.busy and not s.picking
               and not changed(s) then
               close(s)
            end
         end)
      end,
   })
   vim.api.nvim_create_autocmd('BufWipeout', {
      group = group, buffer = buf,
      callback = function() vim.schedule(function() close(s) end) end,
   })
   -- Read the names now rather than in the middle of the first word.
   vim.schedule(function()
      cli.all_projects()
      cli.all_tags()
   end)
end

-- Show the task with this UUID, read fresh from Taskwarrior.
function M.open(uuid)
   fetch(uuid, M.show)
end

return M
