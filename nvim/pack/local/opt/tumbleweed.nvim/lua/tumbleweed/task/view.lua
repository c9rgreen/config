-- tumbleweed.task.view — report buffers.
--
-- A report buffer shows one Taskwarrior report (next by default) narrowed by
-- an optional filter. Tasks keep the report's own order and are grouped by
-- project, each group a fold under its project line; groups come in the
-- order of their first task, so the most urgent project leads. The first
-- cell of a task line shows its urgency as a density (the shading of the
-- diagnostic signs), and priority, due and urgency sit right-aligned in
-- virtual text so descriptions stay in one column.
--
-- The window bar names everything that narrows the list: the report with
-- its own filter, the active context with its read filter (or that the
-- report ignores contexts), and the filter given to :Task, then the number
-- of tasks shown. config.powerline draws it in powerline style.
--
-- Each task line carries an extmark whose id maps to the task's UUID, which
-- is how keys find their task. Re-rendering keeps each window's cursor on
-- the same task and its closed folds closed.
--
-- The buffers refresh after every change made from Neovim, and when
-- anything else (the shell, `task sync`) writes the task database. A
-- read creates and removes SQLite's -wal and -shm files, so the watcher
-- compares the database file's own mtime rather than trusting the directory
-- events; otherwise every refresh would trigger the next one.

local cli = require('tumbleweed.task.cli')
local actions = require('tumbleweed.task.actions')

local M = {}

local ns = vim.api.nvim_create_namespace('tumbleweed.task.rows')
local ns_hl = vim.api.nvim_create_namespace('tumbleweed.task.hl')

-- buf -> { report, filter, gen, marks = {extmark id -> uuid},
--          tasks = {uuid -> task}, headers = {row -> project}, levels }
M.state = {}

-- Urgency thresholds for the density cell.
local DENSITY = { { 15, '█' }, { 10, '▓' }, { 5, '▒' }, { 0.01, '░' } }

local function density(urgency)
   for _, d in ipairs(DENSITY) do
      if urgency >= d[1] then
         return d[2]
      end
   end
   return ' '
end

local function due_group(t)
   local e = cli.epoch(t.due)
   if not e then
      return nil
   end
   local left = e - os.time()
   if left < 0 then
      return 'TumbleweedTaskOverdue'
   elseif left < 2 * 86400 then
      return 'TumbleweedTaskDueSoon'
   end
   return 'TumbleweedTaskDue'
end

function M.foldexpr(lnum)
   local s = M.state[vim.api.nvim_get_current_buf()]
   return s and s.levels[lnum] or '0'
end

function M.uuid_at(buf, row0)
   local s = M.state[buf]
   local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { row0, 0 }, { row0, -1 }, {})
   return s and marks[1] and s.marks[marks[1][1]]
end

-- The buffer name, which shows the active context, if any, after the
-- report and filter: tumbleweed://task/next +home @work.
local function name_for(report, filter, context)
   return 'tumbleweed://task/' .. report .. (filter ~= '' and (' ' .. filter) or '')
      .. (context and (' @' .. context) or '')
end

-- Remember each window's cursor task and closed project folds.
local function save_views(buf)
   local s = M.state[buf]
   local views = {}
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      local row = vim.api.nvim_win_get_cursor(win)[1]
      local v = { row = row, uuid = M.uuid_at(buf, row - 1), header = s.headers[row], closed = {} }
      vim.api.nvim_win_call(win, function()
         for r, project in pairs(s.headers) do
            if vim.fn.foldclosed(r) ~= -1 then
               v.closed[project] = true
            end
         end
      end)
      views[win] = v
   end
   return views
end

local function restore_views(buf, views, focus)
   local s = M.state[buf]
   local rows, header_rows = {}, {}
   for id, uuid in pairs(s.marks) do
      local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, id, {})
      rows[uuid] = pos[1] + 1
   end
   for r, project in pairs(s.headers) do
      header_rows[project] = r
   end
   local count = vim.api.nvim_buf_line_count(buf)
   -- With the capture float open, the window it was opened from takes the
   -- cursor to the new task.
   local current = require('tumbleweed.task.capture').origin() or vim.api.nvim_get_current_win()
   for win, v in pairs(views) do
      local row = (win == current and focus and rows[focus])
         or (v.uuid and rows[v.uuid])
         or (v.header and header_rows[v.header])
         or math.min(v.row, count)
      vim.api.nvim_win_call(win, function()
         vim.cmd('normal! zx')
         for r, project in pairs(s.headers) do
            if v.closed[project] then
               vim.cmd(r .. 'foldclose')
            end
         end
      end)
      vim.api.nvim_win_set_cursor(win, { row, 0 })
   end
end

-- Text for the window bar, with % doubled so it is not read as an item.
local function bar_text(text)
   return (text:gsub('%%', '%%%%'))
end

-- Powerline wedges, for the window bar when config.powerline is set.
local SEP_L, SEP_R, SEP_THIN = '\u{e0b0}', '\u{e0b2}', '\u{e0b1}'

-- The window bar of a report window (see the comment at the top). With
-- config.powerline the report and its filter are blocks joined by wedges,
-- as is the count, in the TumbleweedTaskBarA and TumbleweedTaskBarB colors.
function M.winbar()
   local s = M.state[vim.api.nvim_get_current_buf()]
   if not s then
      return ''
   end
   local powerline = require('tumbleweed').config.task.powerline
   local function segment(label, name, filter)
      return '%#TumbleweedTaskBarLabel#' .. label .. ' %#TumbleweedTaskBarName#' .. bar_text(name) .. '%*'
         .. ((filter and filter ~= '') and (' ' .. bar_text(filter)) or '')
   end
   local has_report_filter = s.report_filter and s.report_filter ~= ''
   local parts = {}
   if not powerline then
      parts[1] = segment('report', s.report, s.report_filter)
   end
   if s.context then
      parts[#parts + 1] = segment('context', s.context, s.context_read)
   elseif s.loaded then
      parts[#parts + 1] = segment('context', 'none')
   end
   if s.filter ~= '' then
      parts[#parts + 1] = '%#TumbleweedTaskBarLabel#filter%* ' .. bar_text(s.filter)
   end
   local count = s.count and (s.count .. (s.count == 1 and ' task' or ' tasks'))

   if not powerline then
      return ' ' .. table.concat(parts, '%#TumbleweedTaskBarLabel#  │  %*') .. '%<%='
         .. (count and ('%#TumbleweedTaskBarLabel#' .. count .. ' %*') or '')
   end
   local head = '%#TumbleweedTaskBarA# ' .. bar_text(s.report) .. ' '
   if has_report_filter then
      head = head .. '%#TumbleweedTaskBarASep#' .. SEP_L .. '%#TumbleweedTaskBarB# ' .. bar_text(s.report_filter)
         .. ' %#TumbleweedTaskBarBSep#' .. SEP_L
   else
      head = head .. '%#TumbleweedTaskBarAEnd#' .. SEP_L
   end
   return head .. '%* ' .. table.concat(parts, ' %#TumbleweedTaskBarLabel#' .. SEP_THIN .. '%* ') .. '%<%='
      .. (count and ('%#TumbleweedTaskBarBSep#' .. SEP_R .. '%#TumbleweedTaskBarB# ' .. count .. ' ') or '')
end

local function render(buf, tasks, err, opts, context, report_filter)
   local s = M.state[buf]
   s.loaded, s.count = true, tasks and #tasks or nil
   s.context_read, s.report_filter = context and context.read, report_filter
   local views = save_views(buf)
   if (context and context.name) ~= s.context then
      s.context = context and context.name
      pcall(vim.api.nvim_buf_set_name, buf, name_for(s.report, s.filter, s.context))
   end

   local lines, levels, headers, rows = {}, {}, {}, {}
   if err then
      lines = vim.split('Taskwarrior: ' .. err, '\n')
   elseif #tasks == 0 then
      lines = { s.context and ('No matching tasks in context ' .. s.context) or 'No matching tasks' }
   else
      local order, groups = {}, {}
      for _, t in ipairs(tasks) do
         local p = t.project or ''
         if not groups[p] then
            groups[p] = {}
            order[#order + 1] = p
         end
         table.insert(groups[p], t)
      end
      for _, p in ipairs(order) do
         lines[#lines + 1] = p == '' and '(no project)' or p
         levels[#lines], headers[#lines] = '>1', p
         for _, t in ipairs(groups[p]) do
            local prefix = '  ' .. density(t.urgency or 0) .. ' '
            local desc = t.description:gsub('[\r\n]+', ' ')
            local tags = (t.tags and #t.tags > 0) and ('  +' .. table.concat(t.tags, ' +')) or ''
            lines[#lines + 1] = prefix .. desc .. tags
            levels[#lines] = '1'
            rows[#rows + 1] = { row = #lines, task = t, prefix = #prefix, desc = #desc }
         end
      end
   end

   vim.bo[buf].modifiable = true
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   vim.api.nvim_buf_clear_namespace(buf, ns_hl, 0, -1)
   s.marks, s.tasks, s.headers, s.levels = {}, {}, headers, levels

   if err or #tasks == 0 then
      vim.api.nvim_buf_set_extmark(buf, ns_hl, 0, 0, {
         end_row = #lines - 1, end_col = #lines[#lines], hl_group = err and 'TumbleweedTaskError' or 'TumbleweedTaskEmpty',
      })
   end

   local counts = {}
   for _, r in ipairs(rows) do
      local p = r.task.project or ''
      counts[p] = (counts[p] or 0) + 1
   end
   for row, p in pairs(headers) do
      local r0 = row - 1
      vim.api.nvim_buf_set_extmark(buf, ns_hl, r0, 0, {
         end_col = #lines[row], hl_group = 'TumbleweedTaskProject',
         virt_text = { { '  ' .. counts[p], 'TumbleweedTaskCount' } },
      })
   end

   for _, r in ipairs(rows) do
      local t, r0 = r.task, r.row - 1
      local virt = {}
      if t.priority then
         vim.list_extend(virt, { { t.priority, 'TumbleweedTaskPriority' .. t.priority }, { '  ' } })
      end
      local rel = cli.relative(t.due)
      if rel then
         vim.list_extend(virt, { { rel, due_group(t) }, { '  ' } })
      end
      virt[#virt + 1] = { ('%5.1f'):format(t.urgency or 0), 'TumbleweedTaskUrgencyValue' }
      local id = vim.api.nvim_buf_set_extmark(buf, ns, r0, 0, {
         virt_text = virt, virt_text_pos = 'right_align',
      })
      s.marks[id], s.tasks[t.uuid] = t.uuid, t

      vim.api.nvim_buf_set_extmark(buf, ns_hl, r0, 2, { end_col = r.prefix - 1, hl_group = 'TumbleweedTaskUrgency' })
      if t.start then
         vim.api.nvim_buf_set_extmark(buf, ns_hl, r0, r.prefix, {
            end_col = r.prefix + r.desc, hl_group = 'TumbleweedTaskActive',
         })
      end
      if #lines[r.row] > r.prefix + r.desc then
         vim.api.nvim_buf_set_extmark(buf, ns_hl, r0, r.prefix + r.desc, {
            end_col = #lines[r.row], hl_group = 'TumbleweedTaskTag',
         })
      end
   end

   restore_views(buf, views, opts and opts.focus)
   vim.cmd.redrawstatus({ bang = true })
end

-- What a report buffer shows, top to bottom: its projects with their
-- tasks as rendered, each marked closed when its fold is closed in `win`.
function M.snapshot(buf, win)
   local s = M.state[buf]
   win = win or vim.fn.bufwinid(buf)
   local groups, current = {}, nil
   for row = 1, vim.api.nvim_buf_line_count(buf) do
      local project = s.headers[row]
      if project then
         local closed = win ~= -1 and vim.api.nvim_win_call(win, function()
            return vim.fn.foldclosed(row) ~= -1
         end)
         current = { project = project, tasks = {}, closed = closed }
         groups[#groups + 1] = current
      else
         local uuid = M.uuid_at(buf, row - 1)
         if uuid and current then
            table.insert(current.tasks, s.tasks[uuid])
         end
      end
   end
   return { report = s.report, filter = s.filter, groups = groups }
end

function M.refresh(buf, opts)
   local s = M.state[buf]
   if not s then
      return
   end
   s.gen = s.gen + 1
   local gen = s.gen
   cli.export(cli.split(s.filter), s.report, function(tasks, err, context, report_filter)
      -- A newer refresh has been started, or the buffer is gone.
      if M.state[buf] ~= s or s.gen ~= gen or not vim.api.nvim_buf_is_valid(buf) then
         return
      end
      render(buf, tasks, err, opts, context, report_filter)
   end)
end

function M.refresh_all(opts)
   for buf in pairs(M.state) do
      M.refresh(buf, opts)
   end
end

-- Watching the task database ------------------------------------------------

local watcher = {}

local function mtime(path)
   local st = path and vim.uv.fs_stat(path)
   return st and (st.mtime.sec .. '.' .. st.mtime.nsec)
end

local function db_mtime()
   return mtime(watcher.db)
end

-- The file Taskwarrior writes on `task context`: the context taskrc if one
-- is set, else the taskrc. Neovim may pick another taskrc later (the other
-- 'background'), so this is the one watched.
local function rc_mtime()
   return mtime(watcher.rc)
end

-- Record the database and taskrc as seen after a write made from Neovim,
-- which refreshes by itself, so the watcher does not refresh a second time.
function M.note_write()
   watcher.mtime = db_mtime()
   watcher.rc_mtime = rc_mtime()
end

-- After a burst of events settles: refresh if the database or the taskrc
-- has changed since it was last seen.
local function settle()
   watcher.timer:stop()
   watcher.timer:start(300, 0, vim.schedule_wrap(function()
      if not watcher.timer then
         return
      end
      local db, rc = db_mtime(), rc_mtime()
      if (db and db ~= watcher.mtime) or (rc and rc ~= watcher.rc_mtime) then
         watcher.mtime, watcher.rc_mtime = db, rc
         cli.invalidate()
         M.refresh_all()
      end
   end))
end

local function unwatch()
   for _, h in ipairs({ watcher.handle, watcher.timer, watcher.rc_handle }) do
      h:close()
   end
   watcher = {}
end

-- Refresh when the taskrc (or context taskrc) changes, as it does when the
-- shell switches context. Its directory is watched, since a rewrite may
-- replace the file.
local function watch_rc()
   local rc = cli.context_taskrc() or cli.taskrc()
   rc = vim.fs.normalize(vim.fn.expand(rc or '~/.taskrc'))
   if not vim.uv.fs_stat(rc) then
      return
   end
   local handle = vim.uv.new_fs_event()
   local ok = handle:start(vim.fs.dirname(rc), {}, function(_, name)
      if name == vim.fs.basename(rc) then
         settle()
      end
   end)
   if not ok then
      return handle:close()
   end
   watcher.rc, watcher.rc_handle = rc, handle
   watcher.rc_mtime = rc_mtime()
end

function M.watch()
   if watcher.handle or watcher.starting or not require('tumbleweed').config.task.watch then
      return
   end
   watcher.starting = true
   cli.run({ '_get', 'rc.data.location' }, function(res)
      watcher.starting = nil
      local dir = res.code == 0 and vim.fs.normalize(vim.trim(res.stdout))
      if not dir or not vim.uv.fs_stat(dir) then
         return
      end
      local handle, timer = vim.uv.new_fs_event(), vim.uv.new_timer()
      local ok = handle:start(dir, {}, settle)
      if not ok then
         handle:close()
         timer:close()
         return
      end
      watcher.handle, watcher.timer = handle, timer
      watcher.db = vim.fs.joinpath(dir, 'taskchampion.sqlite3')
      watcher.mtime = db_mtime()
      watch_rc()
   end)
end

-- Keys ---------------------------------------------------------------------

-- The tasks under the cursor, or on every line of the visual selection.
local function selection(buf)
   local s = M.state[buf]
   local mode = vim.fn.mode()
   local first, last = vim.fn.line('.'), vim.fn.line('.')
   if mode:match('^[vV\22]') then
      first, last = vim.fn.line('v'), vim.fn.line('.')
      if first > last then
         first, last = last, first
      end
      vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
   end
   local tasks = {}
   for row = first, last do
      local uuid = M.uuid_at(buf, row - 1)
      if uuid then
         tasks[#tasks + 1] = s.tasks[uuid]
      end
   end
   return tasks
end

local function with_tasks(buf, fn)
   return function()
      local tasks = selection(buf)
      if #tasks == 0 then
         return vim.notify('No task on this line', vim.log.levels.WARN, { title = 'task' })
      end
      fn(tasks)
   end
end

-- The project of the line under the cursor: its task's, or its header's.
local function project_at(buf)
   local s = M.state[buf]
   local row = vim.fn.line('.')
   local uuid = M.uuid_at(buf, row - 1)
   if uuid then
      return s.tasks[uuid].project
   end
   local p = s.headers[row]
   return p ~= '' and p or nil
end

local function set_filter(buf)
   local s = M.state[buf]
   vim.ui.input({ prompt = 'Filter (' .. s.report .. '): ', default = s.filter }, function(filter)
      if not filter then
         return
      end
      s.filter = vim.trim(filter)
      pcall(vim.api.nvim_buf_set_name, buf, name_for(s.report, s.filter, s.context))
      M.refresh(buf)
   end)
end

-- Leave a report: back to the buffer it replaced in this window, or close
-- the window (or tab page) when the report opened in one of its own.
local function close(buf)
   local win = vim.api.nvim_get_current_win()
   local s = M.state[buf]
   local prev = s and s.prev[win]
   if prev then
      s.prev[win] = nil
      if vim.api.nvim_buf_is_valid(prev) then
         vim.cmd('keepalt buffer ' .. prev)
      else
         vim.cmd('keepalt enew')
      end
   elseif #vim.api.nvim_tabpage_list_wins(0) > 1 or #vim.api.nvim_list_tabpages() > 1 then
      vim.cmd.close()
   else
      vim.api.nvim_buf_delete(buf, { force = true })
   end
end

local KEYS = {
   { 'n', '<CR>', 'Edit task (toggle fold on a project)' },
   { 'n', 'n', 'New tasks in this project' },
   { 'n', 'a', 'Add tasks, starting from project:{this project}' },
   { 'nx', 'd', 'Mark done' },
   { 'nx', 's', 'Start or stop' },
   { 'nx', 'D', 'Set or clear the due date' },
   { 'nx', 'C', 'Pick the due date from a calendar' },
   { 'nx', 'wd', 'Due today' },
   { 'nx', 'wt', 'Due tomorrow' },
   { 'nx', 'ww', 'Due at the end of the work week' },
   { 'nx', 'wm', 'Due next Monday' },
   { 'nx', 'wn', 'Due a week from today' },
   { 'nx', 'wM', 'Due at the end of the month' },
   { 'nx', 'w1-w9', 'Due in 1 to 9 days' },
   { 'nx', 'wx', 'Clear the due date' },
   { 'nx', '>', 'Due a day later ([count] days)' },
   { 'nx', '<', 'Due a day earlier ([count] days)' },
   { 'nx', 'P', 'Set the project' },
   { 'n', 'R', 'Rename this project, on every task' },
   { 'nx', 't', 'Add tags (-tag removes)' },
   { 'nx', 'm', 'Modify' },
   { 'n', 'e', 'Edit in $EDITOR (task edit)' },
   { 'nx', 'A', 'Annotate' },
   { 'nx', '+', 'Raise priority' },
   { 'nx', '-', 'Lower priority' },
   { 'nx', 'x', 'Delete' },
   { 'n', 'u', 'Undo the last change' },
   { 'n', 'gx', 'Open the first link in its annotations' },
   { 'n', '/', 'Change the filter' },
   { 'n', 'c', 'Switch context' },
   { 'n', 'r', 'Refresh' },
   { 'n', 'S', 'Sync with the server' },
   { 'n', 'p', 'Print this view as a PDF' },
   { 'n', 'q', 'Close' },
   { 'n', '?', 'Show these keys' },
}

-- The keys above in a float over the report. Keys that also act on a
-- visual selection are marked. q, Esc or ? closes it, as does leaving it.
local function help()
   local lines, key_width, text_width = {}, 0, 0
   for _, k in ipairs(KEYS) do
      key_width = math.max(key_width, #k[2])
   end
   for _, k in ipairs(KEYS) do
      local line = (' %-' .. key_width .. 's  %s%s '):format(k[2], k[3], k[1] == 'nx' and ' •' or '')
      lines[#lines + 1] = line
      text_width = math.max(text_width, vim.fn.strdisplaywidth(line))
   end
   vim.list_extend(lines, { '', ' • also works on a visual selection' })

   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.bo[buf].bufhidden = 'wipe'
   for i = 1, #KEYS do
      vim.api.nvim_buf_set_extmark(buf, ns_hl, i - 1, 1, { end_col = 1 + key_width, hl_group = 'TumbleweedTaskHelpKey' })
   end
   vim.api.nvim_buf_set_extmark(buf, ns_hl, #lines - 1, 0, { end_col = #lines[#lines], hl_group = 'TumbleweedTaskHelpNote' })

   local width = math.min(math.max(text_width, 36), vim.o.columns - 4)
   local height = math.min(#lines, vim.o.lines - 4)
   local win = vim.api.nvim_open_win(buf, true, {
      relative = 'editor',
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      width = width,
      height = height,
      style = 'minimal',
      title = ' Task keys ',
      title_pos = 'center',
   })
   vim.wo[win].cursorline = false

   local function close()
      if vim.api.nvim_win_is_valid(win) then
         vim.api.nvim_win_close(win, true)
      end
   end
   for _, lhs in ipairs({ 'q', '<Esc>', '?' }) do
      vim.keymap.set('n', lhs, close, { buffer = buf, nowait = true, desc = 'Close help' })
   end
   vim.api.nvim_create_autocmd('WinLeave', { buffer = buf, once = true, callback = close })
end

local function keymaps(buf)
   local function map(modes, lhs, fn, desc)
      for mode in modes:gmatch('.') do
         vim.keymap.set(mode, lhs, fn, { buffer = buf, desc = desc, nowait = true })
      end
   end
   local function task(fn)
      return with_tasks(buf, fn)
   end
   map('n', '<CR>', function()
      local uuid = M.uuid_at(buf, vim.fn.line('.') - 1)
      if uuid then
         require('tumbleweed.task.form').open(uuid)
      elseif M.state[buf].headers[vim.fn.line('.')] then
         vim.cmd('normal! za')
      end
   end, 'Edit task')
   map('n', 'a', function()
      local p = project_at(buf)
      require('tumbleweed.task.capture').open({ default = p and (cli.attribute('project', p) .. ' ') })
   end, 'Add task')
   map('n', 'n', function()
      require('tumbleweed.task.capture').open({ project = project_at(buf) })
   end, 'New task')
   map('nx', 'd', task(actions.done), 'Mark done')
   map('nx', 's', task(actions.toggle), 'Start or stop')
   map('nx', 'D', task(actions.due), 'Set due date')
   map('nx', 'C', task(actions.pick_due), 'Pick due date')
   for _, k in ipairs(actions.due_keys()) do
      map('nx', k[1], function()
         -- Read the count first: leaving the visual selection resets it.
         local count = vim.v.count1
         task(function(ts) k[2](ts, count) end)()
      end, k[3])
   end
   map('nx', 'P', task(actions.project), 'Set project')
   map('n', 'R', function()
      local p = project_at(buf)
      if not p then
         return vim.notify('No project on this line', vim.log.levels.WARN, { title = 'task' })
      end
      actions.rename_project(p)
   end, 'Rename project')
   map('nx', 't', task(actions.tag), 'Tag')
   map('nx', 'm', task(actions.modify), 'Modify')
   map('n', 'e', task(actions.edit), 'Edit in $EDITOR')
   map('nx', 'A', task(actions.annotate), 'Annotate')
   map('nx', '+', task(function(ts) actions.priority(ts, 1) end), 'Raise priority')
   map('nx', '-', task(function(ts) actions.priority(ts, -1) end), 'Lower priority')
   map('nx', 'x', task(actions.delete), 'Delete')
   map('n', 'u', actions.undo, 'Undo')
   map('n', 'gx', task(function(ts) actions.open_url(ts[1]) end), 'Open link')
   map('n', '/', function() set_filter(buf) end, 'Change filter')
   map('n', 'c', actions.context, 'Switch context')
   map('n', 'r', function()
      cli.invalidate()
      M.refresh(buf)
   end, 'Refresh')
   map('n', 'S', actions.sync, 'Sync')
   map('n', 'p', function() require('tumbleweed.task.print').view(buf, vim.api.nvim_get_current_win()) end, 'Print')
   map('n', 'q', function() close(buf) end, 'Close')
   map('n', '?', help, 'Show keys')
end

-- :Add, :Context, :Rename and :Print in a report buffer: short for
-- :Task add, :Task context, :Task rename and :Task print, with the same arguments and completion.
local function commands(buf)
   local function alias(name, sub, nargs, desc)
      vim.api.nvim_buf_create_user_command(buf, name, function(cmd)
         require('tumbleweed.task').command(sub .. ' ' .. cmd.args, cmd.smods)
      end, {
         nargs = nargs,
         desc = desc,
         complete = function(lead, line, pos)
            local rest = line:gsub('^%S+', '', 1)
            local as = 'Task ' .. sub
            return require('tumbleweed.task').complete(lead, as .. rest, pos - #line + #as + #rest)
         end,
      })
   end
   alias('Add', 'add', '*', 'Add a task, as `task add` would, or open the capture float')
   alias('Context', 'context', '?', 'Switch Taskwarrior context ([name|none]), or pick one')
   alias('Rename', 'rename', '+', 'Rename a project and its subprojects ({project} [{name}])')
   alias('Print', 'print', '*', 'Print a Taskwarrior report as a PDF ([report] [filter])')
end

local function window_options(win)
   local wo = vim.wo[win][0]
   wo.foldmethod = 'expr'
   wo.foldexpr = "v:lua.require'tumbleweed.task.view'.foldexpr(v:lnum)"
   wo.wrap = false
   wo.cursorline = true
   wo.number = false
   wo.relativenumber = false
   wo.list = false
   wo.spell = false
   wo.signcolumn = 'no'
   wo.winbar = "%{%v:lua.require'tumbleweed.task.view'.winbar()%}"
   -- The powerline bar's blocks need a fill of their own to stand out from.
   if require('tumbleweed').config.task.powerline then
      wo.winhighlight = 'WinBar:TumbleweedTaskBarFill,WinBarNC:TumbleweedTaskBarFill'
   end
end

-- Show `buf` in the current window, so the report gets its full height, or
-- in a split when `mods` asks for one (`:vertical`, `:tab`, `:botright`).
local function show(buf, mods)
   mods = mods or {}
   local split = mods.vertical or mods.horizontal or (mods.split or '') ~= '' or (mods.tab or -1) >= 0
   if split then
      return vim.cmd({ cmd = 'sbuffer', args = { tostring(buf) }, mods = mods })
   end
   local win, prev = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
   -- keepalt: the window's buffer stays the alternate file, not the report.
   vim.cmd('keepalt buffer ' .. buf)
   if prev ~= buf then
      M.state[buf].prev[win] = prev
   end
end

-- The buffer showing a report, if there is one.
local function find(report, filter)
   for buf, s in pairs(M.state) do
      if s.report == report and s.filter == filter then
         return buf
      end
   end
end

-- A new buffer for a report, not yet in a window.
local function create(report, filter)
   local buf = vim.api.nvim_create_buf(false, true)
   vim.bo[buf].bufhidden = 'wipe'
   vim.bo[buf].modifiable = false
   pcall(vim.api.nvim_buf_set_name, buf, name_for(report, filter))
   M.state[buf] = {
      report = report, filter = filter, gen = 0,
      marks = {}, tasks = {}, headers = {}, levels = {},
      -- The buffer the report replaced, by window, for q to go back to.
      prev = {},
   }
   keymaps(buf)
   commands(buf)

   local group = vim.api.nvim_create_augroup('tumbleweed.task.view.' .. buf, { clear = true })
   vim.api.nvim_create_autocmd('BufWinEnter', {
      group = group, buffer = buf,
      callback = function() window_options(vim.api.nvim_get_current_win()) end,
   })
   vim.api.nvim_create_autocmd('BufWipeout', {
      group = group, buffer = buf,
      callback = function()
         M.state[buf] = nil
         vim.api.nvim_del_augroup_by_id(group)
         if next(M.state) == nil then
            unwatch()
         end
      end,
   })

   return buf
end

-- Render a new buffer once it is in a window: the filetype and first render
-- need the window options BufWinEnter sets.
local function start(buf)
   vim.bo[buf].filetype = 'tumbleweed-task'
   M.refresh(buf)
   M.watch()
end

-- Open a report in the current window (or a split, given `mods`), or go to
-- the window already showing it: in this tab page, or in any, given `:tab`.
function M.open(report, filter, mods)
   local buf = find(report, filter)
   if buf then
      local win = vim.fn.bufwinid(buf)
      if win == -1 and mods and (mods.tab or -1) >= 0 then
         win = vim.fn.win_findbuf(buf)[1] or -1
      end
      if win ~= -1 then
         vim.api.nvim_set_current_win(win)
      else
         show(buf, mods)
      end
      return M.refresh(buf)
   end
   buf = create(report, filter)
   show(buf, mods)
   start(buf)
end

-- Toggle a report panel across the bottom of the tab page, as :copen and
-- :cclose do the quickfix list. It keeps its height when other windows
-- open, close or are equalized.
function M.panel(report, filter, height)
   for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.w[win].tumbleweed_panel then
         if #vim.api.nvim_tabpage_list_wins(0) == 1 then
            return vim.notify('Cannot close the last window', vim.log.levels.WARN, { title = 'task' })
         end
         return vim.api.nvim_win_close(win, false)
      end
   end
   local buf = find(report, filter)
   local new = not buf
   buf = buf or create(report, filter)
   vim.cmd({ cmd = 'sbuffer', args = { tostring(buf) }, mods = { split = 'botright' } })
   local win = vim.api.nvim_get_current_win()
   vim.w[win].tumbleweed_panel = true
   vim.wo[win].winfixheight = true
   vim.api.nvim_win_set_height(win, height)
   if new then
      start(buf)
   else
      M.refresh(buf)
   end
end

return M
