-- tumbleweed.task.capture — the float new tasks are typed in.
--
-- A line is `task add` input: a description with attributes and +tags mixed
-- in. As it is typed, the parts Taskwarrior will take out of the description
-- are highlighted, candidates pop up for the word at the cursor, and a line
-- under the text shows what the task will be, with dates resolved by
-- Taskwarrior itself. That catches a mistyped date before the task is added,
-- and text such as "re:", which Taskwarrior reads as `recur:`.
--
-- Enter adds the task and clears the float for the next one. Every non-blank
-- line is a task of its own, so a pasted list adds one task per line. A line
-- Taskwarrior refuses comes back, along with the ones after it.

local cli = require('tumbleweed.task.cli')
local input = require('tumbleweed.task.input')

local M = {}

local ns = vim.api.nvim_create_namespace('tumbleweed.task.capture')
local MAX_HEIGHT = 10
local HINT = 'Call Bob due:fri project:home +phone pri:H'

-- The open float, or nil: buf, win, origin, project, default, context, added,
-- dates (an input.dates), error.
local state

-- Parsing ----------------------------------------------------------------------

-- The attribute a name stands for. Taskwarrior accepts an abbreviation of
-- two letters or more when only one attribute starts with it; anything else
-- before a colon is text.
function M.resolve(name, columns)
   if vim.tbl_contains(columns, name) then
      return name
   end
   if #name < 2 then
      return nil
   end
   local match
   for _, column in ipairs(columns) do
      if vim.startswith(column, name) then
         if match and match ~= column then
            return nil
         end
         match = column
      end
   end
   return match
end

-- Read a line as `task add` does: `description`, `attrs` by full name,
-- `tags`, and `marks` with the byte range (end-exclusive) and kind of each
-- part that is not description. As in Taskwarrior, the last of a repeated
-- attribute wins, -word is text, and so is everything after a bare --.
function M.parse(line, columns)
   local out = { attrs = {}, tags = {}, marks = {} }
   local words, literal = {}, false
   for _, tok in ipairs(cli.tokens(line)) do
      local name, value = tok.text:match('^([%w_]+):(.*)$')
      local attr = not literal and name and not value:match('^//') and M.resolve(name, columns)
      if literal then
         words[#words + 1] = tok.text
      elseif tok.text == '--' then
         literal = true
      elseif attr then
         out.attrs[attr] = value
         out.marks[#out.marks + 1] = { from = tok.from, to = tok.to, kind = 'attr', name = attr, value = value }
      elseif tok.text:match('^%+[%a_\128-\255][^%s]*$') then
         out.tags[#out.tags + 1] = tok.text:sub(2)
         out.marks[#out.marks + 1] = { from = tok.from, to = tok.to, kind = 'tag' }
      else
         words[#words + 1] = tok.text
      end
   end
   out.description = out.attrs.description or table.concat(words, ' ')
   out.attrs.description = nil
   return out
end

-- Drawing ----------------------------------------------------------------------

local function alive(s)
   return s and s == state and vim.api.nvim_buf_is_valid(s.buf) and vim.api.nvim_win_is_valid(s.win)
end

-- The task a line would make, as highlighted chunks.
local function preview(s, task)
   local chunks = {}
   local function add(text, hl)
      if #chunks > 0 then
         chunks[#chunks + 1] = { ' · ', 'TumbleweedTaskCaptureHint' }
      end
      chunks[#chunks + 1] = { text, hl }
   end
   if task.description == '' then
      add('no description', 'TumbleweedTaskCaptureHint')
   else
      add(task.description, 'TumbleweedTaskCaptureText')
   end
   local attrs = vim.deepcopy(task.attrs)
   local function take(name)
      local value = attrs[name]
      attrs[name] = nil
      return value ~= '' and value or nil
   end
   local project = attrs.project == nil and s.project or take('project')
   attrs.project = nil
   if project then
      add(project, 'TumbleweedTaskProject')
   end
   local priority = take('priority')
   if priority then
      add(priority, priority:match('^[HML]$') and 'TumbleweedTaskPriority' .. priority or 'TumbleweedTaskTag')
   end
   for _, tag in ipairs(task.tags) do
      add('+' .. tag, 'TumbleweedTaskTag')
   end
   for _, name in ipairs(input.DATES) do
      local value = take(name)
      if value then
         local date = s.dates.known[value]
         if date and date.at then
            add(name .. ' ' .. input.date_text(date.at), 'TumbleweedTaskCaptureDate')
         elseif date and date.bad then
            add(name .. ' ' .. value .. '?', 'TumbleweedTaskError')
         else
            add(name .. ' ' .. value, 'TumbleweedTaskCaptureHint')
         end
      end
   end
   local rest = vim.tbl_keys(attrs)
   table.sort(rest)
   for _, name in ipairs(rest) do
      -- An empty value sets nothing, but its word has left the description.
      add(name .. ' ' .. (attrs[name] ~= '' and attrs[name] or '(empty)'), 'TumbleweedTaskCaptureAttr')
   end
   return chunks
end

local function layout(s, height)
   local width = math.max(math.min(require('tumbleweed').config.task.capture.width, vim.o.columns - 4), 10)
   local function fit(text)
      return vim.fn.strdisplaywidth(text) > width and vim.fn.strcharpart(text, 0, width - 2) .. '… ' or text
   end
   local title = ' New task' .. (s.project and (' in ' .. s.project) or '') .. (s.context and (' @' .. s.context) or '') .. ' '
   -- What was just added; otherwise nothing.
   local footer = ''
   if s.last then
      local count = s.added > 1 and (' (%d so far)'):format(s.added) or ''
      footer = { { fit(' Added: ' .. s.last .. count .. ' '), 'TumbleweedTaskActive' } }
   end
   return {
      relative = 'editor',
      width = width,
      height = height,
      row = math.max(math.floor(vim.o.lines / 3) - 2, 0),
      col = math.max(math.floor((vim.o.columns - width) / 2) - 1, 0),
      style = 'minimal',
      border = 'rounded',
      title = fit(title),
      title_pos = 'center',
      footer = footer,
      footer_pos = 'center',
   }
end

local function draw(s)
   if not alive(s) then
      return
   end
   vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
   local cursor = vim.api.nvim_win_get_cursor(s.win)[1] - 1
   local columns = cli.columns()
   local lines = vim.api.nvim_buf_get_lines(s.buf, 0, -1, false)
   for row, line in ipairs(lines) do
      row = row - 1
      local task = M.parse(line, columns)
      for _, m in ipairs(task.marks) do
         local hl = m.kind == 'tag' and 'TumbleweedTaskCaptureTag' or 'TumbleweedTaskCaptureAttr'
         local date = m.kind == 'attr' and input.IS_DATE[m.name] and s.dates.known[m.value]
         if date and date.bad then
            hl = 'TumbleweedTaskError'
         end
         vim.api.nvim_buf_set_extmark(s.buf, ns, row, m.from, { end_col = m.to, hl_group = hl })
      end
      if row == cursor then
         local virt
         if s.error then
            virt = vim.tbl_map(function(l) return { { l, 'TumbleweedTaskError' } } end,
               vim.split(s.error, '\n', { trimempty = true }))
         elseif vim.trim(line) == '' then
            virt = { { { HINT, 'TumbleweedTaskCaptureHint' } } }
         else
            virt = { preview(s, task) }
         end
         vim.api.nvim_buf_set_extmark(s.buf, ns, row, 0, { virt_lines = virt })
      end
   end
   local height = vim.api.nvim_win_text_height(s.win, {}).all
   local max = math.max(math.min(MAX_HEIGHT, vim.o.lines - 6), 1)
   vim.api.nvim_win_set_config(s.win, layout(s, math.max(math.min(height, max), 1)))
end

-- Every date in the text, as typed.
local function typed_dates(s)
   local out = {}
   if alive(s) then
      for _, line in ipairs(vim.api.nvim_buf_get_lines(s.buf, 0, -1, false)) do
         for name, value in pairs(M.parse(line, cli.columns()).attrs) do
            if input.IS_DATE[name] then
               out[#out + 1] = value
            end
         end
      end
   end
   return out
end

-- Completion -------------------------------------------------------------------

-- Candidates for the word that ends `before`, and the byte it starts at
-- (0-based). After project: and + these are projects and tags. A plain word
-- gets them too when it starts one, so neither prefix has to be typed, along
-- with attribute names. `after` is the rest of the line.
function M.candidates(before, after)
   local tokens = cli.tokens(before)
   local token = tokens[#tokens]
   if not token or token.to ~= #before then
      return {}, #before
   end
   local columns = cli.columns()
   local rest = M.parse(before:sub(1, token.from) .. ' ' .. (after or ''), columns)
   local word, out = token.text, {}
   for _, t in ipairs(tokens) do
      if t.text == '--' then
         return out, token.from
      end
   end

   local function add(items, prefix)
      for _, item in ipairs(items) do
         item = prefix and prefix(item) or item
         if item ~= before:sub(token.from + 1) then
            out[#out + 1] = item
         end
      end
   end
   local function project(name)
      return function(value) return cli.attribute(name, value) end
   end
   local function tag(name) return '+' .. name end
   -- A tag the line already has is not offered again.
   local function tags(typed, strict)
      return vim.tbl_filter(function(t) return not vim.tbl_contains(rest.tags, t) end,
         input.matching(cli.all_tags(), typed, strict))
   end

   local name, value = word:match('^([%w_]+):(.*)$')
   if name and M.resolve(name, columns) == 'project' then
      add(input.matching(cli.all_projects(), value), project(name))
   elseif word:match('^%+') then
      add(tags(word:sub(2)), tag)
   elseif name or #word >= 2 and word:match('^[%w_]') then
      local line = 'Task add ' .. word
      add(require('tumbleweed.task').complete(word, line, #line))
      if not name then
         if not rest.attrs.project then
            add(input.matching(cli.all_projects(), word, true), project('project'))
         end
         add(tags(word, true), tag)
      end
   end
   return out, token.from
end

-- The date the calendar changes, given a line and the cursor's byte (0-based):
-- the one at the cursor, else the line's due date, else a new due date after
-- the word at the cursor. `from` and `to` are the bytes to replace, `before`
-- and `after` the spaces to put around it.
function M.date_at(line, col)
   local due
   for _, m in ipairs(M.parse(line, cli.columns()).marks) do
      if m.kind == 'attr' and input.IS_DATE[m.name] then
         local target = { name = m.name, value = m.value, from = m.from, to = m.to, before = '', after = '' }
         if col >= m.from and col <= m.to then
            return target
         elseif m.name == 'due' then
            due = target
         end
      end
   end
   if due then
      return due
   end
   while line:sub(col + 1, col + 1):match('%S') do
      col = col + 1
   end
   return {
      name = 'due', value = '', from = col, to = col,
      before = line:sub(col, col):match('%S') and ' ' or '',
      after = line:sub(col + 1, col + 1) == ' ' and '' or ' ',
   }
end

-- Keys -------------------------------------------------------------------------

local function close(s)
   if s ~= state then
      return
   end
   state = nil
   s.dates.close()
   vim.cmd.stopinsert()
   if vim.api.nvim_win_is_valid(s.win) then
      vim.api.nvim_win_close(s.win, true)
   end
   if vim.api.nvim_buf_is_valid(s.buf) then
      vim.api.nvim_buf_delete(s.buf, { force = true })
   end
end

-- Replace the text, leaving the cursor at the end of line `row`.
local function set_lines(s, lines, row)
   vim.api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
   vim.api.nvim_win_set_cursor(s.win, { row, #lines[row] })
end

-- The lines worth adding: neither blank nor just the text the float starts
-- with.
local function written(s)
   return vim.tbl_filter(function(line)
      line = vim.trim(line)
      return line ~= '' and line ~= vim.trim(s.default)
   end, vim.api.nvim_buf_get_lines(s.buf, 0, -1, false))
end

-- Add every line in order, then make room for the next task. The text is
-- taken out first, so what is typed while Taskwarrior runs is not lost.
function M.submit()
   local s = state
   if not alive(s) or s.busy then
      return
   end
   local lines = written(s)
   if #lines == 0 then
      return close(s)
   end
   s.busy, s.error = true, nil
   set_lines(s, { s.default }, 1)

   local actions = require('tumbleweed.task.actions')
   local function step(i)
      if i > #lines then
         s.busy = false
         if alive(s) and not require('tumbleweed').config.task.capture.keep_open then
            return close(s)
         end
         return draw(s)
      end
      actions.add_line(lines[i], {
         project = s.project,
         cb = function(ok, message)
            if ok then
               s.added, s.last = s.added + 1, M.parse(lines[i], cli.columns()).description
               return step(i + 1)
            end
            s.busy = false
            if not alive(s) then
               return vim.notify(('Not added: %s\n%s'):format(lines[i], message), vim.log.levels.ERROR, { title = 'task' })
            end
            s.error, s.last = message, nil
            local back = vim.list_slice(lines, i)
            set_lines(s, vim.list_extend(back, written(s)), 1)
            s.error_tick = vim.api.nvim_buf_get_changedtick(s.buf)
            draw(s)
         end,
      })
   end
   step(1)
   if vim.fn.mode() == 'n' then
      vim.cmd('startinsert!')
   end
end

local function keymaps(s)
   local function map(mode, lhs, rhs, desc, opts)
      vim.keymap.set(mode, lhs, rhs, vim.tbl_extend('force', { buffer = s.buf, desc = desc, nowait = true }, opts or {}))
   end
   -- Enter takes the text as it stands, so it closes the popup first.
   map('i', '<CR>', function()
      return (vim.fn.pumvisible() == 1 and '<C-y>' or '')
         .. "<Cmd>lua require('tumbleweed.task.capture').submit()<CR>"
   end, 'Add', { expr = true })
   map('n', '<CR>', M.submit, 'Add')
   map('n', '<C-c>', function() close(s) end, 'Close')
   map('i', '<C-c>', function()
      return (vim.fn.pumvisible() == 1 and '<C-e>' or '') .. '<Esc><Cmd>normal q<CR>'
   end, 'Close', { expr = true })
   map('n', 'q', function() close(s) end, 'Close')
   map('n', '<Esc>', function() close(s) end, 'Close')
end

-- The window the open float was opened from, or nil.
function M.origin()
   return alive(state) and state.origin or nil
end

-- Open the float, or go back to the one already open. `opts.project` puts
-- every task in that project unless its line names another, and
-- `opts.default` is text each task starts with.
function M.open(opts)
   opts = opts or {}
   if alive(state) then
      vim.api.nvim_set_current_win(state.win)
      return vim.cmd('startinsert!')
   end

   local buf = vim.api.nvim_create_buf(false, true)
   vim.bo[buf].bufhidden = 'wipe'
   local s = {
      buf = buf, project = opts.project, default = opts.default or '',
      origin = vim.api.nvim_get_current_win(), added = 0,
   }
   s.dates = input.dates(function() draw(s) end)
   state = s
   s.win = vim.api.nvim_open_win(buf, true, layout(s, 2))
   vim.bo[buf].filetype = 'tumbleweed-capture'
   local wo = vim.wo[s.win][0]
   wo.wrap, wo.linebreak, wo.spell, wo.virtualedit = true, true, false, 'none'
   wo.winhighlight = 'NormalFloat:Normal'
   keymaps(s)

   local group = vim.api.nvim_create_augroup('tumbleweed.task.capture', { clear = true })
   input.attach(buf, group, {
      candidates = M.candidates,
      tab = function(complete) complete() end,
      changed = function()
         if not alive(s) then
            return
         end
         -- An error stays until the text is edited; putting the refused
         -- line back is not an edit.
         if vim.api.nvim_buf_get_changedtick(s.buf) ~= s.error_tick then
            s.error = nil
         end
         -- What was added last stays in the footer until typing resumes.
         if #written(s) > 0 then
            s.last = nil
         end
         draw(s)
         s.dates.ask(function() return typed_dates(s) end)
      end,
   })
   input.attach_calendar(buf, s, {
      target = function(col) return M.date_at(vim.api.nvim_get_current_line(), col) end,
      set = function(target, text)
         local row = vim.api.nvim_win_get_cursor(s.win)[1] - 1
         text = target.before .. target.name .. ':' .. text .. target.after
         vim.api.nvim_buf_set_text(buf, row, target.from, row, target.to, { text })
         -- After a new date, go past the space that follows it as well.
         return target.from + #text + (target.value == '' and target.after == '' and 1 or 0)
      end,
   })
   vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'VimResized' }, {
      group = group, buffer = buf,
      callback = function() draw(s) end,
   })
   -- :q and the like.
   vim.api.nvim_create_autocmd('BufWipeout', {
      group = group, buffer = buf,
      callback = function() vim.schedule(function() close(s) end) end,
   })

   set_lines(s, { s.default }, 1)
   vim.cmd('startinsert!')
   draw(s)
   cli.context(function(context)
      s.context = context and context.name
      draw(s)
      -- Read the names now rather than in the middle of the first word.
      cli.all_projects()
      cli.all_tags()
   end)
end

return M
