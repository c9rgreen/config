-- Headless tests. Run from the plugin root:
--   nvim --headless -u NONE -i NONE -l tests/run.lua
-- Those that need Taskwarrior use a database of their own, and are skipped
-- without it.

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)

local dir = vim.fn.tempname()
vim.fn.mkdir(dir .. '/timew/data', 'p')
vim.fn.writefile({ 'data.location=' .. dir, 'news.version=99', 'uda.est.type=duration' }, dir .. '/taskrc')
vim.env.TASKRC, vim.env.TASKDATA, vim.env.TIMEWARRIORDB = dir .. '/taskrc', dir, dir .. '/timew'

vim.cmd('runtime plugin/tumbleweed.lua')
require('tumbleweed').setup({ task = { auto_sync = false, watch = false, context_taskrc = dir .. '/taskrc' } })

local failures, passes = 0, 0
local function test(name, fn)
   local ok, err = xpcall(fn, debug.traceback)
   passes, failures = passes + (ok and 1 or 0), failures + (ok and 0 or 1)
   io.write((ok and 'ok   ' or 'FAIL ') .. name .. '\n' .. (ok and '' or tostring(err) .. '\n'))
end
local function eq(a, b)
   if not vim.deep_equal(a, b) then
      error(('expected %s, got %s'):format(vim.inspect(b), vim.inspect(a)), 2)
   end
end

local cli = require('tumbleweed.task.cli')
local capture = require('tumbleweed.task.capture')
local range = require('tumbleweed.time.range')

local COLUMNS = { 'depends', 'description', 'due', 'end', 'entry', 'est', 'parent', 'priority', 'project', 'recur', 'wait' }
local function parse(line) return capture.parse(line, COLUMNS) end

test('every module loads', function()
   for _, m in ipairs({ 'actions', 'calendar', 'capture', 'cli', 'detail', 'form', 'input', 'pick', 'print', 'view' }) do
      require('tumbleweed.task.' .. m)
   end
   for _, m in ipairs({ 'actions', 'cli', 'pick', 'range', 'status', 'view' }) do
      require('tumbleweed.time.' .. m)
   end
end)

test('split groups quotes and keeps apostrophes', function()
   eq(cli.split([[Fix Bob's pro:"Home work" 'a b' ""]]), { 'Fix', "Bob's", 'pro:Home work', 'a b', '' })
   eq(cli.split('  '), {})
end)

test('tokens carry byte ranges', function()
   eq(cli.tokens(' é due:"a b"'), {
      { text = 'é', from = 1, to = 3 },
      { text = 'due:a b', from = 4, to = 13 },
   })
end)

test('setup merges into both halves', function()
   require('tumbleweed').setup({ time = { step = '5min' } })
   local config = require('tumbleweed').config
   eq({ config.time.step, config.time.gap, config.task.report }, { '5min', 300, 'next' })
end)

test('parse separates attributes and tags from the description', function()
   local t = parse('Call Bob due:fri +phone pri:H')
   eq({ t.description, t.attrs, t.tags }, { 'Call Bob', { due = 'fri', priority = 'H' }, { 'phone' } })
   eq(t.marks[1], { from = 9, to = 16, kind = 'attr', name = 'due', value = 'fri' })
end)

test('parse follows Taskwarrior on abbreviations', function()
   eq(parse('x pro:web').attrs, { project = 'web' })
   eq(parse('x p:web pr:web foo:bar').description, 'x p:web pr:web foo:bar')
   eq(parse('x re: this').attrs, { recur = '' })
end)

test('parse keeps text that only looks special', function()
   eq(parse('see http://a.b/c +1 -zz').description, 'see http://a.b/c +1 -zz')
   eq(parse('x -- due:fri +foo').description, 'x due:fri +foo')
end)

test('the last of a repeated attribute wins', function()
   eq(parse('project:a x project:b').attrs, { project = 'b' })
end)

test('ranges read back what they print', function()
   local r, tags = range.parse({ '2026-09-01', '-', '2026-09-15', 'work' })
   eq({ range.text(r), tags }, { '2026-09-01 - 2026-09-15', { 'work' } })
   eq(range.text(range.shift((range.parse({ '2026-09' })), 1)), '2026-10')
end)

local form = require('tumbleweed.task.form')
local TASK = {
   uuid = 'u', description = 'Fix it', project = 'web', tags = { 'a', 'b' },
   annotations = { { entry = '20261223T170000Z', description = 'old note' } },
}
-- The commands for editing TASK, `edits` being new text by field name.
local function edited(edits, notes)
   local fields = form.fields(TASK, {})
   for _, f in ipairs(fields) do
      f.now = edits[f.name] or f.value
   end
   return form.changes(TASK, fields, notes or {})
end

test('an untouched form changes nothing', function() eq(edited({}, { '' }), {}) end)

test('a form sends only what changed', function()
   eq(edited({ description = 'Fix pri:H it', project = '', priority = 'h', tags = '+b c' }), {
      { 'u', 'modify', 'description:Fix pri:H it', 'project:', 'priority:H', '+c', '-a' },
   })
end)

test('a form rewrites, removes and adds annotations', function()
   eq(edited({ note = 'new' }, { ' more ' }), {
      { 'u', 'denotate', '--', 'old note' }, { 'u', 'annotate', '--', 'new' }, { 'u', 'annotate', '--', 'more' },
   })
   eq(edited({ note = '' }), { { 'u', 'denotate', '--', 'old note' } })
end)

test('a form needs a description', function()
   eq({ edited({ description = ' ' }) }, { nil, 'A task needs a description' })
end)

local calendar = require('tumbleweed.task.calendar')
local function day(y, m, d) return { year = y, month = m, day = d } end

test('calendar weeks start on Monday', function()
   -- December 2026 starts on a Tuesday, February on a Sunday, June on a Monday.
   eq(calendar.first(day(2026, 12, 25)), day(2026, 11, 30))
   eq(calendar.first(day(2026, 2, 1)), day(2026, 1, 26))
   eq(calendar.first(day(2026, 6, 9)), day(2026, 6, 1))
end)

test('calendar weeks have ISO numbers', function()
   eq(calendar.week(day(2026, 1, 1)), 1)
   eq(calendar.week(day(2026, 12, 25)), 52)
   -- 2026 has 53 weeks, and the last runs into 2027.
   eq(calendar.week(day(2027, 1, 3)), 53)
   eq(calendar.week(day(2027, 1, 4)), 1)
   -- The end of 2024 is in week 1 of 2025.
   eq(calendar.week(day(2024, 12, 30)), 1)
end)

test('a month on is clamped to a shorter month', function()
   eq(calendar.add_months(day(2026, 1, 31), 1), day(2026, 2, 28))
   eq(calendar.add_months(day(2028, 2, 29), 12), day(2029, 2, 28))
   eq(calendar.add_months(day(2026, 1, 15), -1), day(2025, 12, 15))
   eq(calendar.add_days(day(2026, 12, 31), 1), day(2027, 1, 1))
end)

test('a picked day keeps its time, or suits the field', function()
   local at = os.time({ year = 2026, month = 1, day = 2, hour = 9, min = 30 })
   eq((calendar.text(day(2026, 12, 25), at, true)), '2026-12-25T09:30')
   eq((calendar.text(day(2026, 12, 25), nil, true)), '2026-12-25T23:59')
   eq((calendar.text(day(2026, 12, 25), nil, false)), '2026-12-25')
end)

test('renames cover subprojects and nothing else', function()
   local renames = require('tumbleweed.task.actions').renames
   local names = { 'web', 'web.api', 'webby', 'site' }
   eq({ renames(names, 'web', 'new') }, { { { 'web', 'new' }, { 'web.api', 'new.api' } }, {} })
   eq(select(2, renames(names, 'web', 'site')), { 'site' })
   eq((renames(names, 'we', 'x')), {})
end)

test('renames into or out of themselves go in a safe order', function()
   local renames = require('tumbleweed.task.actions').renames
   eq({ renames({ 'a', 'a.b' }, 'a', 'a.b') }, { { { 'a.b', 'a.b.b' }, { 'a', 'a.b' } }, {} })
   eq({ renames({ 'a.b', 'a.b.b' }, 'a.b', 'a') }, { { { 'a.b', 'a' }, { 'a.b.b', 'a.b' } }, {} })
end)

-- With Taskwarrior -------------------------------------------------------------

local function wait(fn)
   if not vim.wait(5000, fn, 10) then
      error('timed out', 2)
   end
end
local function tasks()
   local out = vim.json.decode(vim.system({ 'task', 'rc.json.array=on', 'rc.verbose=nothing', 'export' }, { text = true }):wait().stdout)
   table.sort(out, function(a, b) return a.description < b.description end)
   return out
end
local function float_lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
local function is_open() return vim.bo.filetype == 'tumbleweed-capture' end

if vim.fn.executable('task') == 1 then
   tasks() -- creates the database, which concurrent first runs race to do

   test('dates resolve as task add reads them', function()
      local got = {}
      for _, v in ipairs({ '2027-01-15', '2d', 'zzz' }) do
         require('tumbleweed.task.input').resolve_date(v, function(at) got[v] = at or false end)
      end
      wait(function() return vim.tbl_count(got) == 3 end)
      eq(os.date('%Y-%m-%d', got['2027-01-15']), '2027-01-15')
      eq(math.abs(got['2d'] - os.time() - 2 * 86400) < 4000, true)
      eq(got.zzz, false)
   end)

   test('the float adds each line and stays open', function()
      capture.open({ project = 'home stuff' })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one +a', '', 'two project:web' })
      capture.submit()
      wait(function() return #tasks() == 2 end)
      local t = tasks()
      eq({ t[1].description, t[1].project, t[1].tags }, { 'one', 'home stuff', { 'a' } })
      eq({ t[2].description, t[2].project }, { 'two', 'web' })
      eq({ is_open(), float_lines() }, { true, { '' } })
   end)

   test('a refused line comes back with the rest', function()
      wait(function()
         vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'three', 'bad due:zzz', 'four' })
         capture.submit()
         return #float_lines() == 1
      end)
      wait(function() return #float_lines() > 1 end)
      eq(#tasks(), 3)
      eq({ float_lines()[1], float_lines()[2] }, { 'bad due:zzz', 'four' })
   end)

   test('submitting nothing closes the float', function()
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { '' })
      capture.submit()
      eq(is_open(), false)
      capture.open({ default = 'project:web ' })
      eq(float_lines(), { 'project:web ' })
      capture.submit()
      eq(is_open(), false)
   end)

   test('candidates complete the word at the cursor', function()
      cli.invalidate()
      eq({ capture.candidates('x project:h') }, { { 'project:"home stuff"' }, 2 })
      eq({ capture.candidates('x pro:"home s') }, { { 'pro:"home stuff"' }, 2 })
      eq((capture.candidates('x pro:STUFF')), { 'pro:"home stuff"' })
      eq(vim.tbl_contains((capture.candidates('x +')), '+a'), true)
      eq((capture.candidates('x -a')), {})
   end)

   test('plain words offer projects and tags', function()
      vim.system({ 'task', 'add', 'project:work.site', '+Urgent', 'five' }):wait()
      cli.invalidate()
      eq((capture.candidates('fix ho')), { 'project:"home stuff"' })
      eq((capture.candidates('fix sit')), { 'project:work.site' })
      eq((capture.candidates('fix ite')), {})
      eq((capture.candidates('fix urg')), { '+Urgent' })
      eq((capture.candidates('fix h')), {})
      eq((capture.candidates('project:web ho')), {})
      eq((capture.candidates('ho', ' project:web')), {})
      eq((capture.candidates('-- ho')), {})
      eq(vim.tbl_contains((capture.candidates('+Urgent +')), '+Urgent'), false)
   end)

   test('names of finished tasks are offered last', function()
      vim.system({ 'task', 'rc.confirmation=no', 'project:web', 'done' }):wait()
      cli.invalidate()
      local all = cli.all_projects()
      eq({ all[#all], vim.tbl_contains(cli.projects(), 'web') }, { 'web', false })
      vim.system({ 'task', 'add', '+gone', '+also', 'six' }):wait()
      vim.system({ 'task', 'rc.confirmation=no', '+gone', 'done' }):wait()
      cli.invalidate()
      local tags = cli.all_tags()
      eq({ vim.list_slice(tags, #tags - 5, #tags - 4), vim.tbl_contains(cli.tags(), 'gone') }, { { 'also', 'gone' }, false })
   end)

   local function task_named(name)
      return vim.iter(tasks()):find(function(t) return t.description == name end)
   end
   local function open_form(name)
      form.open(task_named(name).uuid)
      wait(function() return vim.bo.filetype == 'tumbleweed-form' end)
   end
   local function keys(k) vim.api.nvim_feedkeys(vim.keycode(k), 'tx', false) end

   test('fields follow edits, deletions and undo', function()
      vim.system({ 'task', 'add', 'project:p', 'pri:H', '+t', 'seven' }):wait()
      open_form('seven')
      eq(vim.list_slice(float_lines(), 1, 4), { 'seven', 'p', 'H', 't' })
      keys('ggdd')
      keys('u')
      keys('ggccseven b<Esc>') -- description
      keys('jcc<Esc>jdd') -- project emptied, priority line deleted
      keys('ggOabove<Esc>') -- a line of no field is an annotation
      vim.cmd.write()
      local t = task_named('seven b')
      eq({ t.project, t.priority, t.tags, t.annotations[1].description }, { nil, nil, { 't' }, 'above' })
      wait(function() return float_lines()[1] == 'seven b' end)
      vim.cmd.quit()
   end)

   test('a refused form stays open and saves nothing', function()
      open_form('seven b')
      keys('ggAx<Esc>4jccnonsense<Esc>')
      vim.cmd.write()
      eq({ vim.bo.filetype, vim.bo.modified, task_named('seven bx') }, { 'tumbleweed-form', true, nil })
      vim.cmd('quit!')
   end)

   test('candidates suit the field', function()
      eq((form.candidates('priority', '', '')), { 'H', 'M', 'L' })
      eq((form.candidates('due', 'tom', '')), { 'tomorrow' })
      eq({ form.candidates('tags', 'Urgent ur', '') }, { {}, 7 })
      eq((form.candidates('tags', 'ur', '')), { 'Urgent' })
      eq((form.candidates('project', 'STUFF', '')), { 'home stuff' })
   end)

   local function in_calendar() return vim.bo.filetype == 'tumbleweed-calendar' end

   test('the calendar picks a date for the form', function()
      vim.system({ 'task', 'add', 'due:2026-12-25T09:30', 'eight' }):wait()
      open_form('eight')
      keys('<C-d>')
      eq(in_calendar(), true)
      eq(vim.api.nvim_buf_get_lines(0, 0, 2, false), {
         '      Mo  Tu  We  Th  Fr  Sa  Su ', ' W49  30   1   2   3   4   5   6 ',
      })
      eq(vim.api.nvim_win_get_config(0).title[1][1], ' due · 2026-12 ')
      keys('2l]')
      keys('<CR>')
      eq({ vim.bo.filetype, vim.api.nvim_get_current_line() }, { 'tumbleweed-form', '2027-01-27T09:30' })
      keys('<C-d>')
      keys('jq')
      eq(vim.api.nvim_get_current_line(), '2027-01-27T09:30')
      vim.cmd.write()
      eq(os.date('%Y-%m-%d %H:%M', cli.epoch(task_named('eight').due)), '2027-01-27 09:30')
      vim.cmd('quit!')
   end)

   test('the capture float knows which date to change', function()
      local at = function(line, col)
         local t = capture.date_at(line, col)
         return { t.name, t.from, t.to, t.before, t.after }
      end
      eq(at('', 0), { 'due', 0, 0, '', ' ' })
      eq(at('Call Bob', 6), { 'due', 8, 8, ' ', ' ' })
      eq(at('Call  Bob', 5), { 'due', 5, 5, '', '' })
      eq(at('x wait:fri due:sat', 4), { 'wait', 2, 10, '', '' })
      eq(at('x wait:fri due:sat', 0), { 'due', 11, 18, '', '' })
   end)

   test('a project is renamed on every task', function()
      for _, args in ipairs({ { 'project:old', 'r1' }, { 'project:old.sub', 'r2' }, { 'project:older', 'r3' } }) do
         vim.system(vim.list_extend({ 'task', 'add' }, args)):wait()
      end
      vim.system({ 'task', 'r1', 'done' }):wait()
      -- An active context must not hide any of them.
      vim.system({ 'task', 'rc.confirmation=no', 'config', 'context.w.read', 'project:old' }):wait()
      local said = {}
      local real_notify, real_confirm = vim.notify, vim.fn.confirm
      vim.notify = function(m) said[#said + 1] = m end
      local asked = 0
      vim.fn.confirm = function() asked = asked + 1 return 2 end
      local actions = require('tumbleweed.task.actions')

      actions.rename_project('old', 'older')
      wait(function() return asked == 1 end)
      eq({ task_named('r1').project, #said }, { 'old', 0 })

      actions.rename_project('old', 'new name')
      wait(function() return #said == 2 end)
      vim.notify, vim.fn.confirm = real_notify, real_confirm
      eq({ task_named('r1').project, task_named('r2').project, task_named('r3').project },
         { 'new name', 'new name.sub', 'older' })
      eq(said, { 'Renamed old to new name: 2 tasks in 2 projects', 'Still filtering by old: context w' })
   end)
end

vim.fn.delete(dir, 'rf')
io.write(('\n%d passed, %d failed\n'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
