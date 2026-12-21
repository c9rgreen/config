-- Headless tests. Run from the repo root:
--   nvim --headless -u NONE -i NONE -l tests/run.lua

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
vim.env.TEKTITE_STATE_FILE = vim.fn.tempname() .. '-state.json'
vim.cmd('runtime plugin/tektite.lua')
-- Headless Neovim has an 80x24 grid; keep the sidebars narrow.
vim.o.virtualedit = 'onemore'
require('tektite').setup({ explorer = { width = 16 }, panel = { width = 20 } })

local failures, passes = 0, 0
local function test(name, fn)
   local ok, err = xpcall(fn, debug.traceback)
   if ok then
      passes = passes + 1
      io.write('ok   ' .. name .. '\n')
   else
      failures = failures + 1
      io.write('FAIL ' .. name .. '\n' .. tostring(err) .. '\n')
   end
end
local function eq(a, b, msg)
   if not vim.deep_equal(a, b) then
      error((msg or 'not equal') .. ': expected ' .. vim.inspect(b) .. ', got ' .. vim.inspect(a), 2)
   end
end
local function truthy(v, msg)
   if not v then
      error(msg or 'expected truthy', 2)
   end
end

-- A small vault on disk.
local vault_dir = vim.fn.tempname() .. '-vault'
local function write(rel, text)
   local p = vault_dir .. '/' .. rel
   vim.fn.mkdir(vim.fs.dirname(p), 'p')
   local f = assert(io.open(p, 'w'))
   f:write(text)
   f:close()
end
vim.fn.mkdir(vault_dir .. '/.obsidian', 'p')
write('.obsidian/daily-notes.json', '{"folder":"Daily","format":"YYYY-MM-DD"}')
write('Welcome.md', table.concat({
   '---',
   'aliases: [Home, Start]',
   'tags:',
   '  - intro',
   '---',
   '# Welcome',
   'See [[Ideas]] and [[Projects/Plan|the plan]] and [[Missing Note]].',
   'Also [ideas](Ideas.md) and #tag/sub and `[[not a link]]` #123.',
   '```',
   '[[in code]] #nocode',
   '```',
   '## Section two',
   '- [ ] task one',
   '- [x] task done',
   '> [!warning] Careful',
   '> body',
}, '\n'))
write('Ideas.md', '# Ideas\nBack to [[Welcome#Section two]].\n#tag/sub #other\n')
write('Projects/Plan.md', '# Plan\nLinks [[Ideas]] and [[Home]].\n')
write('Archive/Ideas.md', '# Old ideas\n')
write('image.png', 'png')

local vault = require('tektite.vault')
local parse = require('tektite.parse')

test('parse: links, tags, headings, aliases, code skipped', function()
   local lines = vim.split(io.open(vault_dir .. '/Welcome.md'):read('*a'), '\n')
   local res = parse.parse(lines)
   local targets = vim.tbl_map(function(l) return l.target end, res.links)
   eq(targets, { 'Ideas', 'Projects/Plan', 'Missing Note', 'Ideas.md' })
   eq(res.links[2].alias, 'the plan')
   eq(res.links[4].kind, 'md')
   local tags = vim.tbl_map(function(t) return t.tag end, res.tags)
   table.sort(tags)
   eq(tags, { 'intro', 'tag/sub' })
   eq(vim.tbl_map(function(h) return h.text end, res.headings), { 'Welcome', 'Section two' })
   eq(res.aliases, { 'Home', 'Start' })
end)

test('parse: wikilink parts', function()
   eq({ parse.split_wikilink('Note#Head|Alias') }, { 'Note', 'Head', 'Alias' })
   eq({ parse.split_wikilink('Note') }, { 'Note', nil, nil })
end)

local v
test('vault: index and resolve', function()
   v = vault.get(vault_dir)
   truthy(v.indexed, 'indexed')
   eq(v:resolve('Ideas', 'Welcome.md'), 'Ideas.md')
   eq(v:resolve('ideas'), 'Ideas.md')
   eq(v:resolve('Ideas', 'Archive/Other.md'), 'Archive/Ideas.md')
   eq(v:resolve('Projects/Plan'), 'Projects/Plan.md')
   eq(v:resolve('Plan'), 'Projects/Plan.md')
   eq(v:resolve('Home'), 'Welcome.md')
   eq(v:resolve('image.png'), 'image.png')
   eq(v:resolve('Missing Note'), nil)
   eq(v:link_text('Projects/Plan.md'), 'Plan')
   eq(v:link_text('Ideas.md'), 'Ideas')
   eq(v:link_text('Archive/Ideas.md'), 'Archive/Ideas')
   truthy(v.dirs['Projects'], 'dirs tracked')
end)

test('vault: backlinks, unresolved, tags', function()
   local back = vim.tbl_map(function(b) return b.from end, v:backlinks('Ideas.md'))
   table.sort(back)
   eq(back, { 'Projects/Plan.md', 'Welcome.md', 'Welcome.md' })
   eq(#v:backlinks('Welcome.md'), 2)
   local d = v:derived()
   truthy(d.unresolved['missing note'], 'unresolved')
   eq(d.tags['tag/sub'].count, 2)
end)

test('daily: moment formats', function()
   local daily = require('tektite.daily')
   local t = os.time({ year = 2026, month = 3, day = 1, hour = 9, min = 5 })
   eq(daily.format('YYYY-MM-DD', t), '2026-03-01')
   eq(daily.format('dddd, MMMM Do YYYY', t), 'Sunday, March 1st 2026')
   eq(daily.format('[Week] WW, ddd', t), 'Week 09, Sun')
   eq(daily.format('HH:mm A', t), '09:05 AM')
   eq(daily.expand('# {{title}} {{date:YYYY}}', 'X', t), '# X 2026')
end)

test('mathtext: unicode', function()
   local m = require('tektite.mathtext')
   eq(m.convert('\\alpha + \\beta^2 \\leq \\frac{1}{2}'), 'α + β² ≤ 1/2')
   eq(m.convert('x_i \\in \\mathbb{R}'), 'xᵢ ∈ ℝ')
   eq(m.convert('\\sqrt{x+1}'), '√(x+1)')
   eq(m.convert('\\unknown{a}'), '\\unknowna')
end)

local ws
test('workspace: opens with explorer and panel', function()
   ws = require('tektite').open(vault_dir)
   truthy(ws, 'workspace')
   truthy(ws:valid(ws.explorer), 'explorer window')
   truthy(ws:valid(ws.panel), 'panel window')
   local ex_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(ws.explorer), 0, -1, false)
   truthy(vim.tbl_contains(ex_lines, '▶ Projects'), 'folder row: ' .. vim.inspect(ex_lines))
   truthy(vim.tbl_contains(ex_lines, '· Welcome'), 'note row')
end)

test('icons: mini.icons in explorer, picker, panel and tabs', function()
   _G.MiniIcons = {
      get = function(category, name)
         if category == 'directory' then
            return 'D', 'MiniIconsAzure', false
         end
         return name:match('%.md$') and 'M' or 'F', 'MiniIconsGrey', false
      end,
   }
   local explorer = require('tektite.explorer')
   explorer.render(ws)
   local ebuf = vim.api.nvim_win_get_buf(ws.explorer)
   local rows = vim.api.nvim_buf_get_lines(ebuf, 0, -1, false)
   truthy(vim.tbl_contains(rows, '▶ D Projects'), vim.inspect(rows))
   -- File icons sit under the folder icons, past the fold marker column.
   truthy(vim.tbl_contains(rows, '  M Welcome'), vim.inspect(rows))
   truthy(vim.tbl_contains(rows, '  F image.png'), vim.inspect(rows))
   -- The icon carries its mini.icons highlight.
   local found = false
   for _, m in ipairs(vim.api.nvim_buf_get_extmarks(ebuf, -1, 0, -1, { details = true })) do
      if m[4].hl_group == 'MiniIconsAzure' then
         found = true
      end
   end
   truthy(found, 'folder icon highlight')
   -- Picker rows get the icon before the text, outside the match.
   require('tektite.actions').open_switcher()
   local list_buf
   for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local b = vim.api.nvim_win_get_buf(w)
      if vim.bo[b].filetype == 'tektitepicker' then
         list_buf = b
      end
   end
   local first = vim.api.nvim_buf_get_lines(list_buf, 0, 1, false)[1]
   truthy(first:match('^ [MF] '), first)
   vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)
   vim.wait(50)
   -- Off again: markers come back.
   require('tektite.config').options.icons = false
   explorer.render(ws)
   rows = vim.api.nvim_buf_get_lines(ebuf, 0, -1, false)
   truthy(vim.tbl_contains(rows, '· Welcome'), vim.inspect(rows))
   require('tektite.config').options.icons = 'auto'
   _G.MiniIcons = nil
   explorer.render(ws)
end)

test('render: § headings and link icons', function()
   ws:open_note('Welcome.md')
   local buf = vim.api.nvim_get_current_buf()
   local render = require('tektite.render')
   local ns = vim.api.nvim_create_namespace('tektite.render')
   local function marks(row)
      local out = {}
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
         out[#out + 1] = { col = m[3], conceal = m[4].conceal, virt = m[4].virt_text and m[4].virt_text[1][1], hl = m[4].hl_group }
      end
      return out
   end
   local function has(list, pred)
      for _, x in ipairs(list) do
         if pred(x) then
            return x
         end
      end
   end
   render.refresh(buf)
   -- '## Section two' is line 12 (0-based 11): both #s drawn as §.
   local h2 = marks(11)
   truthy(has(h2, function(m) return m.col == 0 and m.conceal == '§' and m.hl == 'TektiteH2' end), vim.inspect(h2))
   truthy(has(h2, function(m) return m.col == 1 and m.conceal == '§' end), vim.inspect(h2))
   local opts = require('tektite.config').options
   opts.render.heading = { '◉', '○' }
   render.refresh(buf)
   h2 = marks(11)
   truthy(has(h2, function(m) return m.col == 0 and m.conceal == '○' end), vim.inspect(h2))
   truthy(has(h2, function(m) return m.col == 1 and m.conceal == '' end), vim.inspect(h2))
   opts.render.heading = false
   render.refresh(buf)
   truthy(has(marks(11), function(m) return m.col == 0 and m.conceal == '' end), 'marker hidden')
   opts.render.heading = '§'
   -- No icons without mini.icons; with it, a glyph before each link.
   render.refresh(buf)
   truthy(not has(marks(6), function(m) return m.virt end), 'no link icons')
   _G.MiniIcons = { get = function(_, name) return name:match('%.md$') and 'M' or 'F', 'MiniIconsGrey', false end }
   render.refresh(buf)
   local links = marks(6) -- 'See [[Ideas]] and [[Projects/Plan|the plan]] and [[Missing Note]].'
   truthy(has(links, function(m) return m.col == 4 and m.virt == 'M ' and m.hl == nil end), vim.inspect(links))
   truthy(has(links, function(m) return m.virt == 'M ' and m.col > 40 end), 'missing note gets an icon too')
   _G.MiniIcons = nil
   render.refresh(buf)
end)

test('render: task checkbox states', function()
   local render = require('tektite.render')
   local ns = vim.api.nvim_create_namespace('tektite.render')
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_name(buf, v.root .. '/Tasks.md')
   vim.b[buf].tektite_root = v.root
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '- [ ] open', '- [x] done', '- [/] doing', '- [-] dropped', '  * [?] ask', '- [q] other' })
   local function box(row)
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
         if m[4].conceal and m[4].conceal ~= '' then
            return m[4].conceal, m[4].hl_group
         end
      end
   end
   local function struck(row)
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
         if m[4].hl_group == 'TektiteTaskDoneText' then
            return true
         end
      end
      return false
   end
   -- Unicode without mini.icons.
   render.refresh(buf)
   eq({ box(0) }, { '☐', 'TektiteTaskOpen' })
   eq({ box(1) }, { '☑', 'TektiteTaskDone' })
   eq({ box(2) }, { '◐', 'TektiteTaskProgress' })
   eq({ box(3) }, { '☒', 'TektiteTaskCancelled' })
   eq({ box(4) }, { '?', 'TektiteTaskQuestion' })
   eq({ box(5) }, { '☑', 'TektiteTaskDone' }, 'unknown counts as checked')
   eq({ struck(0), struck(1), struck(2), struck(3) }, { false, true, false, true })
   -- Nerd Font glyphs with mini.icons, unless its style is ascii.
   _G.MiniIcons = { get = function() return 'M', 'MiniIconsGrey', false end, config = { style = 'glyph' } }
   render.refresh(buf)
   eq(box(0), '\u{f0131}')
   eq(box(1), '\u{f0c52}')
   _G.MiniIcons.config.style = 'ascii'
   render.refresh(buf)
   eq(box(0), '☐')
   _G.MiniIcons = nil
   -- Per-state overrides.
   local opts = require('tektite.config').options
   opts.render.tasks = { x = { '✔', 'DiagnosticOk' } }
   render.refresh(buf)
   eq({ box(1) }, { '✔', 'DiagnosticOk' })
   eq(struck(1), false)
   eq(box(0), '☐')
   opts.render.tasks = 'auto'
   vim.api.nvim_buf_delete(buf, { force = true })
   local hl = vim.api.nvim_get_hl(0, { name = 'TektiteTaskDoneText' })
   eq(hl.strikethrough, true)
end)

test('parse: comments and footnotes', function()
   local spans, open = parse.comment_spans('a %%x%% b %%y', false)
   eq(spans, { { 3, 7 }, { 11, 13 } })
   eq(open, true)
   spans, open = parse.comment_spans('still hidden %% shown', true)
   eq(spans, { { 1, 15 } })
   eq(open, false)
   spans, open = parse.comment_spans('`%%` code', false)
   eq({ #spans, open }, { 0, false })
   eq(parse.blank('a %%x%% b', { { 3, 7 } }), 'a       b')
   local f = parse.line_footnotes('[^n1]: see[^2] and ^[inline [x]] `[^no]`')
   eq(vim.tbl_map(function(x) return { x.label, x.def or false, x.inline or false } end, f),
      { { 'n1', true, false }, { '2', false, false }, { 'inline [x]', false, true } })
   eq(require('tektite.mathtext').superscript('12'), '¹²')
   eq(require('tektite.mathtext').superscript('Q'), nil)
end)

test('render: comments, highlights, footnotes, mermaid', function()
   local render = require('tektite.render')
   local ns = vim.api.nvim_create_namespace('tektite.render')
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_name(buf, v.root .. '/Marks.md')
   vim.b[buf].tektite_root = v.root
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      'Keep %%hidden [[Ideas]]%% this ==bright== and a == b == c.', -- 0
      '%%', -- 1
      'all #gone', -- 2
      '%%', -- 3
      'Note[^1] and ^[aside].', -- 4
      '```mermaid', -- 5
      'graph TD', -- 6
      '```', -- 7
      '[^1]: The note.', -- 8
   })
   local function marks(row)
      local out = {}
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
         local d = m[4]
         out[#out + 1] = { col = m[3], end_col = d.end_col, conceal = d.conceal, lines = d.conceal_lines,
            virt = d.virt_text and d.virt_text[1][1], hl = d.hl_group }
      end
      return out
   end
   local function has(list, pred)
      for _, x in ipairs(list) do
         if pred(x) then
            return x
         end
      end
   end
   -- Reading mode.
   vim.b[buf].tektite_mode = 'reading'
   render.refresh(buf)
   local m0 = marks(0)
   truthy(has(m0, function(m) return m.col == 5 and m.end_col == 25 and m.conceal == '' end), 'inline comment hidden: ' .. vim.inspect(m0))
   truthy(not has(m0, function(m) return m.hl == 'TektiteLink' end), 'no link decoration inside a comment')
   truthy(has(m0, function(m) return m.col == 33 and m.end_col == 39 and m.hl == 'TektiteHighlight' end), 'highlight')
   truthy(has(m0, function(m) return m.col == 31 and m.conceal == '' end), 'highlight marker hidden')
   eq(#vim.tbl_filter(function(m) return m.hl == 'TektiteHighlight' end, m0), 1, 'spaced == left alone')
   for row = 1, 3 do
      truthy(has(marks(row), function(m) return m.lines == '' end), 'comment line hidden: ' .. row)
   end
   truthy(not has(marks(2), function(m) return m.hl == 'TektiteTag' end), 'no tag inside a comment')
   local m4 = marks(4)
   truthy(has(m4, function(m) return m.virt == '¹' end), 'footnote superscript: ' .. vim.inspect(m4))
   truthy(has(m4, function(m) return m.hl == 'TektiteFootnote' and m.col == 13 end), 'inline footnote coloured')
   truthy(has(marks(5), function(m) return m.virt == '◇ Mermaid diagram' end), 'mermaid label')
   truthy(has(marks(6), function(m) return m.virt == '│ ' end), 'mermaid bar')
   local m7 = marks(7)
   truthy(has(m7, function(m) return m.conceal == '' and m.end_col == 3 end), 'closing fence blanked')
   truthy(not has(m7, function(m) return m.lines end), 'closing fence line kept for image plugins')
   truthy(has(marks(8), function(m) return m.virt == '¹' end), 'definition superscript')
   -- Editing mode: comments dimmed, footnotes coloured, nothing hidden.
   vim.b[buf].tektite_mode = 'editing'
   render.refresh(buf)
   m0 = marks(0)
   truthy(has(m0, function(m) return m.col == 5 and m.hl == 'TektiteComment' end), 'inline comment dimmed')
   truthy(has(marks(2), function(m) return m.hl == 'TektiteComment' end), 'comment line dimmed')
   truthy(not has(marks(2), function(m) return m.lines end), 'not hidden while editing')
   truthy(has(marks(4), function(m) return m.hl == 'TektiteFootnote' and m.col == 4 end), 'footnote coloured')
   truthy(not has(marks(7), function(m) return m.lines end), 'fence shown while editing')
   -- Switched off.
   local opts = require('tektite.config').options
   opts.render.comments, opts.render.mermaid = false, false
   render.refresh(buf)
   truthy(not has(marks(2), function(m) return m.hl == 'TektiteComment' end), 'comments off')
   truthy(not has(marks(6), function(m) return m.hl == 'TektiteMermaidCode' end), 'mermaid off')
   opts.render.comments, opts.render.mermaid = true, true
   vim.api.nvim_buf_delete(buf, { force = true })
end)

test('explorer: clicking the header cycles the sort', function()
   local explorer = require('tektite.explorer')
   explorer.render(ws)
   local bar = vim.wo[ws.explorer].winbar
   local win = tonumber(bar:match('^%%(%d+)@v:lua%.TektiteExplorerSortClick@'))
   eq(win, ws.explorer, bar)
   local before = ws.ex.sort
   local sorts = explorer.sorts
   local idx = vim.fn.index(sorts, before) + 1
   _G.TektiteExplorerSortClick(win, 1, 'l')
   eq(ws.ex.sort, sorts[idx % #sorts + 1])
   _G.TektiteExplorerSortClick(win, 1, 'r')
   eq(ws.ex.sort, before)
   _G.TektiteExplorerSortClick(win, 1, 'r')
   eq(ws.ex.sort, sorts[(idx - 2) % #sorts + 1])
   _G.TektiteExplorerSortClick(win, 1, 'm')
   eq(ws.ex.sort, sorts[(idx - 2) % #sorts + 1], 'middle click ignored')
   _G.TektiteExplorerSortClick(win, 1, 'l')
   eq(ws.ex.sort, before)
   local text = vim.api.nvim_eval_statusline(vim.wo[ws.explorer].winbar, { winid = ws.explorer, use_winbar = true }).str
   truthy(text:find('modified', 1, true), text)
end)

test('explorer: nested rows are indented under a guide', function()
   local explorer = require('tektite.explorer')
   local e = ws.ex
   local ebuf = vim.api.nvim_win_get_buf(ws.explorer)
   local function rows()
      explorer.render(ws)
      return vim.api.nvim_buf_get_lines(ebuf, 0, -1, false)
   end
   e.expanded['Projects'] = true
   local r = rows()
   truthy(vim.tbl_contains(r, '▼ Projects'), vim.inspect(r))
   truthy(vim.tbl_contains(r, '│ · Plan'), vim.inspect(r))
   local guide = false
   for _, m in ipairs(vim.api.nvim_buf_get_extmarks(ebuf, -1, 0, -1, { details = true })) do
      guide = guide or m[4].hl_group == 'TektiteIndentGuide'
   end
   truthy(guide, 'guide highlight')
   -- With icons a file is indented past its folder's icon.
   _G.MiniIcons = { get = function(category) return category == 'directory' and 'D' or 'M', 'MiniIconsGrey', false end }
   r = rows()
   truthy(vim.tbl_contains(r, '▼ D Projects'), vim.inspect(r))
   truthy(vim.tbl_contains(r, '│   M Plan'), vim.inspect(r))
   _G.MiniIcons = nil
   require('tektite.config').options.explorer.indent_guides = false
   r = rows()
   truthy(vim.tbl_contains(r, '  · Plan'), vim.inspect(r))
   require('tektite.config').options.explorer.indent_guides = true
   e.expanded['Projects'] = nil
   rows()
end)

-- mini.pick and mini.fuzzy, when mini.nvim is installed.
local has_mini = pcall(vim.cmd.packadd, 'mini.nvim') and pcall(require, 'mini.pick')

-- Open a picker in mini.pick, type `keys` into it and wait for it to close.
-- `config` adds to mini.pick's setup.
local function with_mini_pick(keys, open, config)
   require('mini.pick').setup(vim.tbl_deep_extend('force', { delay = { async = 1, busy = 1 } }, config or {}))
   vim.api.nvim_feedkeys(vim.keycode(keys), 't', false)
   -- A picker still open when the keys run out would wait for one more, and
   -- headless Neovim then exits with status 0: the run would end as a pass.
   -- Close the picker instead and fail the test.
   local starved = false
   local getcharstr = vim.fn.getcharstr
   vim.fn.getcharstr = function(...)
      if vim.fn.getchar(1) == 0 then
         starved = true
         vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 't', false)
      end
      return getcharstr(...)
   end
   local ok, err = pcall(open)
   vim.fn.getcharstr = getcharstr
   if not ok then
      error(err, 0)
   end
   vim.wait(200, function() return not MiniPick.is_picker_active() end)
   _G.MiniPick = nil
   truthy(not starved, 'mini.pick was still open after its keys: ' .. keys)
end

test('picker: opens in mini.pick when it is set up', function()
   if not has_mini then
      return io.write('     (skipped: mini.nvim is not installed)\n')
   end
   local picked, how, created
   local opts = {
      title = 't',
      items = { { text = 'alpha' }, { text = 'beta' }, { text = 'gamma' } },
      on_select = function(item, _, h) picked, how = item.text, h end,
      on_create = function(q) created = q end,
   }
   with_mini_pick('bt<CR>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return picked ~= nil end)
   eq({ picked, how }, { 'beta', 'edit' })
   picked = nil
   with_mini_pick('gm<C-v>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return picked ~= nil end)
   eq({ picked, how }, { 'gamma', 'vsplit' })
   -- No match: <CR> takes the "Create ..." row.
   with_mini_pick('delta<CR>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return created ~= nil end)
   eq(created, 'delta')
   -- A partial match keeps the row last: <C-p> wraps to it.
   created = nil
   with_mini_pick('al<C-p><CR>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return created ~= nil end)
   eq(created, 'al')
   -- mini.pick's match cache does not stand in for tektite's matching: no
   -- row without a name to create, so <C-p> wraps to the last item.
   picked = nil
   with_mini_pick('<C-p><CR>', function() require('tektite.picker').open(opts) end, { options = { use_cache = true } })
   vim.wait(100, function() return picked ~= nil end)
   eq(picked, 'gamma')
end)

test('picker: mini.pick with a live source, an initial query and extra keys', function()
   if not has_mini then
      return io.write('     (skipped: mini.nvim is not installed)\n')
   end
   local picked, extra
   local opts = {
      title = 'live',
      query = 'ab',
      items = function(q, done) done(q == '' and {} or { { text = q .. '-1' }, { text = q .. '-2' } }) end,
      on_select = function(item) picked = item.text end,
      keys = { ['<C-f>'] = function(q) extra = q end },
   }
   with_mini_pick('c<C-n><CR>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return picked ~= nil end)
   eq(picked, 'abc-2')
   with_mini_pick('<C-f>', function() require('tektite.picker').open(opts) end)
   vim.wait(100, function() return extra ~= nil end)
   eq(extra, 'ab')
   -- A key that leaves the query alone (here an unmapped one) does not leave
   -- the picker waiting for results: `busy` is its state as it reads <CR>.
   local busy
   local getcharstr = vim.fn.getcharstr
   vim.fn.getcharstr = function(...)
      busy = (MiniPick.get_picker_state() or {}).is_busy
      return getcharstr(...)
   end
   picked = nil
   with_mini_pick('c<C-j><C-n><CR>', function() require('tektite.picker').open(opts) end)
   vim.fn.getcharstr = getcharstr
   vim.wait(100, function() return picked ~= nil end)
   eq({ picked, busy }, { 'abc-2', false })
end)

test('palette: mini.pick when set up, the built-in picker on request', function()
   if not has_mini then
      return io.write('     (skipped: mini.nvim is not installed)\n')
   end
   local actions = require('tektite.actions')
   with_mini_pick('Toggle left sidebar<CR>', actions.open_palette)
   vim.wait(100, function() return not ws:valid(ws.explorer) end)
   eq(not ws:valid(ws.explorer), true, 'chosen action ran')
   ws:toggle_left()
   require('mini.pick').setup()
   require('tektite.config').options.picker = 'builtin'
   actions.open_palette()
   eq(MiniPick.is_picker_active(), false, 'builtin picker forced')
   truthy(vim.bo.filetype == 'tektiteprompt', 'builtin prompt')
   vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)
   vim.wait(50)
   require('tektite.config').options.picker = 'auto'
   _G.MiniPick = nil
end)

test('insert current date and time', function()
   local actions = require('tektite.actions')
   local daily = require('tektite.daily')
   local today = daily.format('YYYY-MM-DD')
   eq(actions.date_text('date'), today)
   eq(actions.date_text('time'), daily.format('HH:mm'))
   ws.vault.templates_settings.dateFormat = 'DD/MM/YYYY'
   eq(actions.date_text('date'), daily.format('DD/MM/YYYY'))
   require('tektite.config').options.editing.date_format = 'YYYY'
   eq(actions.date_text('date'), daily.format('YYYY'))
   require('tektite.config').options.editing.date_format = nil
   ws.vault.templates_settings.dateFormat = nil
   ws:open_note('Ideas.md')
   local buf = vim.api.nvim_get_current_buf()
   require('tektite.note').set_mode(buf, 'reading')
   -- Normal mode: after the cursor, switching a reading note to editing.
   vim.api.nvim_win_set_cursor(0, { 1, 0 })
   actions.run('insert_date')
   eq(vim.b[buf].tektite_mode, 'editing')
   eq(vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1], '#' .. today .. ' Ideas')
   -- Insert mode: <C-g>d types the date at the cursor.
   vim.api.nvim_buf_set_lines(buf, 1, 1, false, { 'Due: ' })
   vim.api.nvim_win_set_cursor(0, { 2, 0 })
   vim.api.nvim_feedkeys('A' .. vim.keycode('<C-g>d') .. '!' .. vim.keycode('<Esc>'), 'mx', false)
   eq(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1], 'Due: ' .. today .. '!')
   vim.cmd('silent! undo 0')
   vim.bo[buf].modified = false
   require('tektite.note').set_mode(buf, 'reading')
end)

test('workspace: open note, reading mode, panel views', function()
   ws:open_note('Welcome.md')
   local buf = vim.api.nvim_get_current_buf()
   eq(vim.b[buf].tektite_mode, 'reading')
   eq(vim.bo[buf].modifiable, false)
   local pbuf = vim.api.nvim_win_get_buf(ws.panel)
   local panel = require('tektite.panel')
   panel.show(ws, 'outline')
   eq(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), { ' Welcome', '   Section two' })
   panel.show(ws, 'backlinks')
   local bl = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
   eq(bl[1], ' 2 linked mentions')
   panel.show(ws, 'links')
   local links = table.concat(vim.api.nvim_buf_get_lines(pbuf, 0, -1, false), '|')
   truthy(links:find('Missing Note'), links)
   panel.show(ws, 'tags')
   local tags = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)
   truthy(vim.tbl_contains(tags, ' ▸ #tag/sub 2'), vim.inspect(tags))
   local status = require('tektite.tabs').status(buf, ws)
   truthy(status:find('READING') and status:find('2 backlinks'), status)
end)

test('note: toggle mode and edit helpers', function()
   local note = require('tektite.note')
   local buf = vim.api.nvim_get_current_buf()
   note.toggle_mode(buf)
   eq(vim.b[buf].tektite_mode, 'editing')
   eq(vim.bo[buf].modifiable, true)
   vim.api.nvim_win_set_cursor(0, { 13, 0 })
   note.toggle_task()
   eq(vim.api.nvim_get_current_line(), '- [x] task one')
   note.toggle_task()
   eq(vim.api.nvim_get_current_line(), '- [ ] task one')
end)

test('note: follow link to existing and to new note', function()
   local note = require('tektite.note')
   vim.api.nvim_win_set_cursor(0, { 7, 8 }) -- on [[Ideas]]
   truthy(note.follow(), 'followed')
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'Ideas.md')
   -- [[Welcome#Section two]] jumps to the heading
   vim.api.nvim_win_set_cursor(0, { 2, 12 })
   truthy(note.follow(), 'followed heading')
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'Welcome.md')
   eq(vim.api.nvim_win_get_cursor(0)[1], 12)
   -- [[Missing Note]] creates it
   vim.api.nvim_win_set_cursor(0, { 7, 62 })
   local line = vim.api.nvim_get_current_line()
   local s = line:find('[[Missing', 1, true)
   vim.api.nvim_win_set_cursor(0, { 7, s + 2 })
   truthy(note.follow(), 'followed missing')
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'Missing Note.md')
   truthy(vim.uv.fs_stat(vault_dir .. '/Missing Note.md'), 'file created')
   truthy(v:resolve('Missing Note'), 'now resolves')
end)

test('note: footnotes jump and preview', function()
   local note = require('tektite.note')
   local prev = vim.api.nvim_get_current_buf()
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_set_current_buf(buf)
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'Text[^a] here.', '', '[^a]: First line', '    second line', 'after' })
   eq({ note.footnote_definition(buf, 'a') }, { 3, { 'First line', 'second line' } })
   eq({ note.footnote_reference(buf, 'a') }, { 1, 4 })
   vim.api.nvim_win_set_cursor(0, { 1, 5 })
   eq(note.under_cursor().kind, 'footnote')
   truthy(note.preview_footnote(), 'preview opens')
   local float
   for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_get_config(w).relative ~= '' then
         float = w
      end
   end
   truthy(float, 'float shown')
   local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false), '\n')
   truthy(text:find('second line', 1, true), text)
   vim.api.nvim_win_close(float, true)
   vim.api.nvim_win_set_cursor(0, { 2, 0 })
   eq(note.preview_footnote(), false)
   vim.api.nvim_set_current_buf(prev)
   vim.api.nvim_buf_delete(buf, { force = true })
end)

test('note: list continuation', function()
   local note = require('tektite.note')
   eq(note.cr_plan('- [ ] one', 9), { marker = '- [ ] ' })
   eq(note.cr_plan('  - two', 7), { marker = '  - ' })
   eq(note.cr_plan('3. three', 8), { marker = '4. ' })
   eq(note.cr_plan('> quoted', 8), { marker = '> ' })
   eq(note.cr_plan('- ', 2), { clear = true })
   eq(note.cr_plan('plain', 5), nil)
   eq(note.cr_plan('- item', 0), nil) -- cursor before the marker
   -- Typed for real:
   local buf = vim.api.nvim_get_current_buf()
   note.set_mode(buf, 'editing')
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
   vim.api.nvim_feedkeys(vim.keycode('ggi- item<CR>two<CR><CR>after<Esc>'), 'xt', false)
   eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { '- item', '- two', 'after' })
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '' })
   vim.api.nvim_feedkeys(vim.keycode('ggi  1. a<CR>b<Esc>'), 'xt', false)
   eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { '  1. a', '  2. b' })
   vim.bo[buf].modified = false
end)

test('ops: rename rewrites links', function()
   ws:open_note('Projects/Plan.md')
   local ok = require('tektite.ops').rename(ws, 'Projects/Plan.md', 'Roadmap')
   eq(ok, 'Projects/Roadmap.md')
   local text = io.open(vault_dir .. '/Welcome.md'):read('*a')
   truthy(text:find('[[Projects/Roadmap|the plan]]', 1, true), text)
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'Roadmap.md')
   -- Renaming Ideas updates [[Ideas]] and the Markdown link.
   require('tektite.ops').rename(ws, 'Ideas.md', 'Thoughts')
   text = io.open(vault_dir .. '/Welcome.md'):read('*a')
   truthy(text:find('See [[Thoughts]]', 1, true), text)
   truthy(text:find('[ideas](Thoughts.md)', 1, true), text)
   local roadmap = io.open(vault_dir .. '/Projects/Roadmap.md'):read('*a')
   truthy(roadmap:find('[[Thoughts]]', 1, true), roadmap)
end)

test('ops: move_to moves a note and rewrites links', function()
   local ops = require('tektite.ops')
   eq(ops.move_to(ws, 'Projects/Roadmap.md', ''), 'Roadmap.md')
   local text = io.open(vault_dir .. '/Welcome.md'):read('*a')
   truthy(text:find('[[Roadmap|the plan]]', 1, true), text)
   eq(ops.move_to(ws, 'Roadmap.md', 'Archive/Old'), 'Archive/Old/Roadmap.md')
   truthy(ws.vault.dirs['Archive/Old'])
   text = io.open(vault_dir .. '/Welcome.md'):read('*a')
   -- A bare name stays bare while it is unique.
   truthy(text:find('[[Roadmap|the plan]]', 1, true), text)
   eq(ops.move_to(ws, 'Archive/Old/Roadmap.md', 'Projects'), 'Projects/Roadmap.md')
   eq(ops.move_to(ws, 'Projects/Roadmap.md', 'Projects'), nil)
end)

if has_mini then
   test('ops: move_note picks a folder in mini.pick', function()
      ws:open_note('Projects/Roadmap.md')
      with_mini_pick('Archive<CR>', function() require('tektite.actions').run('move_note') end)
      vim.wait(200, function() return ws.vault.files['Archive/Roadmap.md'] ~= nil end)
      truthy(ws.vault.files['Archive/Roadmap.md'], 'not moved')
      eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':h:t'), 'Archive')
      require('tektite.ops').move_to(ws, 'Archive/Roadmap.md', 'Projects')
   end)
end

test('daily: creates note in folder', function()
   require('tektite.actions').run('daily_note')
   local name = vim.api.nvim_buf_get_name(0)
   truthy(name:find('/Daily/' .. os.date('%Y-%m-%d') .. '.md', 1, true), name)
end)

test('graph: opens, lays out, renders, closes', function()
   ws:close_explorer()
   ws:close_panel()
   local graph = require('tektite.graph').open(ws)
   for _ = 1, 200 do
      if not graph:step() then
         break
      end
   end
   graph:fit()
   graph:render()
   local lines = vim.api.nvim_buf_get_lines(graph.buf, 0, -1, false)
   eq(#lines, vim.api.nvim_win_get_height(graph.win))
   local text = table.concat(lines, '\n')
   truthy(text:find('Welcome'), 'label drawn:\n' .. text .. vim.inspect(graph.cam) .. vim.inspect(vim.tbl_map(function(n) return { n.label, n.x, n.y, n.cx, n.cy } end, graph.nodes)))
   truthy(#graph.nodes >= 5, 'nodes')
   graph:step_sel(1)
   truthy(graph:selected(), 'selected')
   graph:select_dir(1, 0)
   graph.tags = true
   graph:rebuild()
   truthy(graph.by_id['#tag/sub'], 'tag node')
   graph:close()
   truthy(vim.bo.filetype ~= 'tektitegraph', 'closed')
   ws:open_explorer(false)
   ws:open_panel(false)
end)

test('graph: local graph', function()
   ws:open_note('Welcome.md')
   local graph = require('tektite.graph').open(ws, 'Welcome.md')
   truthy(graph.by_id['Welcome.md'], 'root')
   truthy(not graph.by_id['Archive/Ideas.md'], 'unrelated note excluded')
   graph:close()
end)

test('tabs: close and reopen', function()
   local tabs = require('tektite.tabs')
   ws:open_note('Welcome.md')
   local before = #tabs.list(ws)
   tabs.close(ws)
   eq(#tabs.list(ws), before - 1)
   tabs.reopen(ws)
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t'), 'Welcome.md')
   local bar = vim.api.nvim_eval_statusline(vim.wo.winbar, { winid = 0, use_winbar = true, maxwidth = 1000 }).str
   truthy(bar:find('Welcome'), bar .. ' | ' .. vim.wo.winbar .. ' | ' .. vim.inspect(vim.tbl_map(vim.api.nvim_buf_get_name, tabs.list(ws))))
end)

test('powerline: window bars as blocks and wedges', function()
   local opts = require('tektite.config').options
   opts.powerline = true
   ws:open_note('Welcome.md')
   local function text(win)
      return vim.api.nvim_eval_statusline(vim.wo[win].winbar, { winid = win, use_winbar = true, maxwidth = 1000 }).str
   end
   local tabs = vim.wo[ws.main].winbar
   local raw = require('tektite.tabs').winbar
   vim.g.statusline_winid = ws.main
   truthy(raw():find('%#TektiteBarA#', 1, true), raw())
   truthy(raw():find('@v:lua.TektiteTabClick@', 1, true), 'tabs stay clickable')
   truthy(text(ws.main):find('Welcome \u{e0b0}', 1, true), text(ws.main))
   truthy(text(ws.main):find('\u{e0b2} READING', 1, true), text(ws.main))
   truthy(text(ws.panel):find('\u{e0b0}', 1, true), text(ws.panel))
   require('tektite.explorer').render(ws)
   local bar = vim.wo[ws.explorer].winbar
   eq(tonumber(bar:match('^%%(%d+)@v:lua%.TektiteExplorerSortClick@')), ws.explorer, bar)
   truthy(text(ws.explorer):find('\u{e0b0}', 1, true), text(ws.explorer))
   opts.powerline = false
   require('tektite.explorer').render(ws)
   truthy(not text(ws.main):find('\u{e0b0}', 1, true), 'plain again')
   eq(vim.wo[ws.main].winbar, tabs)
end)

test('tabs: :bd keeps the layout', function()
   local W = require('tektite.workspace')
   local p = W._parse_bufcmd
   eq(p('bd') and select(1, p('bd')), 'bdelete')
   eq(select(2, p('bw!')), '!')
   eq(select(1, p('bun 1')), 'bunload')
   eq(p('b'), nil)
   eq(p('bd 1 2'), nil)
   eq(p('buffers'), nil)
   local function layout()
      local out = {}
      for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
         out[#out + 1] = (w == ws.explorer and 'E') or (w == ws.panel and 'P') or 'N'
      end
      return table.concat(out)
   end
   local widths = function() return vim.api.nvim_win_get_width(ws.explorer) .. '/' .. vim.api.nvim_win_get_width(ws.panel) end
   local function wait() vim.wait(50, function() return false end) end
   ws:open_note('Welcome.md')
   ws:open_note('Projects/Plan.md')
   eq(layout(), 'ENP')
   local w0 = widths()
   -- Typed :bd, through the command line.
   vim.api.nvim_feedkeys(':bd\r', 'tx', false)
   wait()
   eq(layout(), 'ENP', 'typed :bd')
   eq(widths(), w0)
   local shown = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(ws:main_win()))
   truthy(shown:match('%.md$') and not shown:match('Plan%.md$'), 'neighbour tab shown: ' .. shown)
   eq(vim.fn.bufnr('Plan.md') == -1 or not vim.bo[vim.fn.bufnr('Plan.md')].buflisted, true, 'Plan deleted')
   -- :bd that skips the command line (a <Cmd> mapping): the window comes back.
   ws:open_note('Projects/Plan.md')
   vim.api.nvim_set_current_win(ws:main_win())
   vim.cmd('bdelete')
   wait()
   eq(layout(), 'ENP', '<Cmd>bd')
   eq(widths(), w0)
   eq(vim.api.nvim_get_current_win(), ws.main)
   -- :q in the note window still closes the workspace when it is not the
   -- last tab.
   vim.cmd('tabnew')
   local other = vim.api.nvim_get_current_tabpage()
   vim.api.nvim_set_current_tabpage(ws.tab)
   vim.api.nvim_set_current_win(ws:main_win())
   local tab = ws.tab
   vim.cmd('quit')
   wait()
   eq(vim.api.nvim_tabpage_is_valid(tab), false, ':q closes the workspace')
   vim.api.nvim_set_current_tabpage(other)
   ws = W.open(v.root, 'Welcome.md')
   v = ws.vault -- closing the last workspace on a vault drops it
   truthy(ws:valid(ws.explorer) and ws:valid(ws.panel), 'reopened')
end)

test('sidebars toggle back from an empty buffer', function()
   vim.api.nvim_set_current_win(ws:main_win())
   vim.cmd('enew')
   truthy(vim.fn.maparg('<leader>[', 'n') ~= '', 'global keys in empty buffer')
   ws:toggle_left()
   eq(not ws:valid(ws.explorer), true)
   vim.api.nvim_feedkeys(vim.keycode('<leader>['), 'mx', false)
   eq(not not ws:valid(ws.explorer), true)
   vim.cmd('bdelete')
   ws:open_note('Welcome.md')
end)

test('focus mode hides and restores sidebars', function()
   ws:toggle_focus()
   truthy(not ws:valid(ws.explorer) and not ws:valid(ws.panel), 'hidden')
   ws:toggle_focus()
   truthy(ws:valid(ws.explorer) and ws:valid(ws.panel), 'restored')
end)

test('picker: filters and selects', function()
   local picked
   local st = require('tektite.picker').open({
      title = 't',
      items = { { text = 'alpha' }, { text = 'beta' }, { text = 'gamma' } },
      on_select = function(item) picked = item.text end,
   })
   local ibuf = vim.api.nvim_get_current_buf()
   vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { 'bt' })
   vim.api.nvim_exec_autocmds('TextChanged', { buffer = ibuf })
   eq(#st.results, 1)
   eq(st.results[1].item.text, 'beta')
   vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'x', false)
   vim.wait(100, function() return picked ~= nil end)
   eq(picked, 'beta')
end)

test('palette and help open', function()
   require('tektite.actions').run('open_palette')
   truthy(vim.bo.filetype == 'tektiteprompt', 'palette prompt')
   vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)
   vim.wait(50)
   require('tektite.help').show('graph')
   local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
   truthy(lines[1] == 'Graph', vim.inspect(lines[1]))
   vim.api.nvim_win_close(0, true)
end)

test('uri: parse', function()
   local ops = require('tektite.ops')
   local p = ops.parse_uri('obsidian://open?vault=My%20Notes&file=Folder%2FIdea')
   eq(p.action, 'open')
   eq(p.vault, 'My Notes')
   eq(p.file, 'Folder/Idea')
   eq(ops.uri(v, 'Projects/Roadmap.md'), 'obsidian://open?vault=' .. vim.fs.basename(vault_dir) .. '&file=Projects%2FRoadmap')
end)

test('watcher: picks up external edits', function()
   write('External.md', '# From outside\n[[Welcome]]\n')
   local ok = vim.wait(3000, function() return v.files['External.md'] ~= nil and v:note('External.md') ~= nil end, 50)
   truthy(ok, 'external file indexed')
end)

-- Excalidraw drawings, in the plugin's file layout.
local SCENE_EMPTY = 'N4IgLgngDgpiBcIYA8DGBDANgSwCYCd0B3EAGhADcZ8BnbAewDsEAmcmTGAWxkbBoQBtUHgQh0ZcNDiJ8MVGHSMA5p0nYaAEQ4wwMXAjD4ArjAC+AXXLooUAMqK9CYGfIAzbJwHwXZoA'
local SCENE_ONE = 'N4IgLgngDgpiBcIYA8DGBDANgSwCYCd0B3EAGhADcZ8BnbAewDsEAmcmTGAWxkbBoQBtUHgQh8ARjLhocRPhiow6RgHNO05AgAM5CDvJE8YABYIJ23SBMxsqk2AQA2KzTD56AaxgBhepnp8MQBiCRgwsOkAI3RUT1UPAFdGXD8AoMR3FRoodAU+aQAzbExMAGVIDUQaf1FyNw9vAHVjM3g2cXpE+0YYGgF4CXJ6XNRsSHNLchV1OVcYGFxzcipaBmZBleo6JgA5JlQ5IZBsGgARDhgwRYRCrBoYcgSuqABJXAHBAF1yKK6UgCinB4fAGjESpXISRSvX6CHBkJAhUIPHe8IhmHIOEYnnRiICcRu8DumAe9XcXhgFQgVRANRwS3IiSguHQ1yWgwAvj8QOgoFAKmy5KAKNgYEQAEKxeLQ1L+QIhQpK5UgTnkYqcAbATmcoA'
local function drawing(compressed)
   return table.concat({
      '---',
      '',
      'excalidraw-plugin: parsed',
      'tags: [excalidraw]',
      '',
      '---',
      '==⚠  Switch to EXCALIDRAW VIEW in the MORE OPTIONS menu of this document. ⚠==',
      '',
      '',
      '# Excalidraw Data',
      '',
      '## Text Elements',
      'Box ^r1',
      '',
      '%%',
      '## Drawing',
      '```compressed-json',
      compressed:sub(1, 256),
      '',
      compressed:sub(257),
      '```',
      '%%',
   }, '\n')
end
write('Excalidraw/Sketch.excalidraw.md', drawing(SCENE_ONE))
write('Excalidraw/Blank.excalidraw.md', drawing(SCENE_EMPTY))

local ex = require('tektite.excalidraw')
ex.cache_dir = vim.fn.tempname() .. '-excalidraw'

test('excalidraw: decode, detect, anchor', function()
   local lz = require('tektite.lzstring')
   eq(lz.decompress_base64('Q==='), '')
   eq(lz.decompress_base64('BYUwNmD2AEoTcpA='), 'hello hello hello')
   eq(lz.decompress_base64('N4IgLgngDgpiBcIYA8DGBDANgSwCYCd0B3EAGiUxgFsYA7MAZwQG1QwUwEQAJAS80wB7AASBkcmGBeDcAAeyAC+AXVlA'),
      '{"type":"excalidraw","elements":[{"text":"Héllo ✓ 😀"}]}')
   eq(lz.decompress_base64('B418ZXTt/DFOS1b0c17Pd/wYUcSaWeRZVdTbXfQ408y62+x519z73/wMFDhI0WPETJU6TNlz5CxUuUrVa9Rs1btO3Xv0HDR4ydMsgA=='),
      ('x'):rep(5000))

   local lines = vim.split(drawing(SCENE_ONE), '\n')
   truthy(ex.is_drawing(lines, nil), 'by frontmatter')
   truthy(ex.is_drawing({}, '/v/a.excalidraw.md'), 'by name')
   truthy(not ex.is_drawing({ '# Note' }, '/v/a.md'), 'plain note')
   eq(ex.anchor(lines), 6) -- the banner
   eq(ex.anchor({ '---', 'excalidraw-plugin: parsed', '---', 'x', '# Excalidraw Data' }), 4)
   eq(ex.anchor({ '---', 'excalidraw-plugin: parsed', '---', 'x' }), 3)

   local block, compressed = ex.block(table.concat(lines, '\n'))
   eq(compressed, true)
   local scene = vim.json.decode(ex.scene_json(block, compressed))
   eq(scene.elements[1].id, 'r1')
   local plain = '## Drawing\n```json\n{"elements":[]}\n```\n'
   eq({ ex.block(plain) }, { '{"elements":[]}', false })
end)

test('excalidraw: embeds, drawing files, notices', function()
   local function note_buf(rel, lines, mode)
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(buf, v.root .. '/' .. rel)
      vim.b[buf].tektite_root = v.root
      vim.b[buf].tektite_mode = mode or 'reading'
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      return buf
   end
   v:add_file('Excalidraw/Sketch.excalidraw.md')
   v:add_file('Excalidraw/Blank.excalidraw.md')
   local buf = note_buf('Embeds.md', {
      '![[Sketch.excalidraw]]', -- 0: embed
      'Just a link: [[Sketch.excalidraw]]', -- 1: plain link, no image
      'Hidden %%![[Sketch.excalidraw]]%%', -- 2: in a comment
      '```',
      '![[Sketch.excalidraw]]', -- 4: in code
      '```',
      '![[Sketch.excalidraw|300]] and ![[Missing.excalidraw]]', -- 6: sized, unresolved
      '![[image.png]]', -- 7: not a drawing
   })
   local items = ex.items(buf)
   eq(#items, 2, vim.inspect(items))
   eq(items[1].row, 0)
   eq(items[2].row, 6)
   eq(items[2].width_px, 300)
   eq(items[1].key, items[2].key)

   local sketch = v.root .. '/Excalidraw/Sketch.excalidraw.md'
   local lines = vim.split(drawing(SCENE_ONE), '\n')
   local dbuf = note_buf('Excalidraw/Sketch.excalidraw.md', lines, 'reading')
   items = ex.items(dbuf)
   eq(#items, 1)
   eq(items[1].row, 6)
   vim.b[dbuf].tektite_mode = 'editing'
   eq(#ex.items(dbuf), 0)

   -- Notices: an empty drawing, and a missing CLI.
   local got
   ex.render(v.root .. '/Excalidraw/Blank.excalidraw.md', 'light', function(png, err) got = { png, err } end)
   eq(got[1], nil)
   eq(got[2].text, '◇ empty drawing')
   local cfg = require('tektite.config').options.excalidraw
   local cli = cfg.cli
   cfg.cli = 'tektite-no-such-cli'
   got = nil
   ex.render(sketch, 'light', function(png, err) got = { png, err } end)
   cfg.cli = cli
   truthy(got and got[2] and got[2].text:find('@excalidraw/cli'), vim.inspect(got))

   -- A cached PNG is used as is.
   local info = ex.info(sketch)
   local png = ex.png_path(info.hash, 'light')
   vim.fn.mkdir(ex.cache_dir, 'p')
   vim.fn.writefile({ 'png' }, png)
   got = nil
   ex.render(sketch, 'light', function(p) got = p end)
   eq(got, png)
   vim.fn.delete(png)
   vim.api.nvim_buf_delete(buf, { force = true })
   vim.api.nvim_buf_delete(dbuf, { force = true })
end)

test('render: drawing file in reading mode', function()
   local render = require('tektite.render')
   local ns = vim.api.nvim_create_namespace('tektite.render')
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_name(buf, v.root .. '/Excalidraw/View.excalidraw.md')
   vim.b[buf].tektite_root = v.root
   local lines = vim.split(drawing(SCENE_ONE), '\n')
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   local function marks()
      local hidden, anchor = 0, nil
      for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
         local d = m[4]
         if d.conceal_lines then
            hidden = hidden + 1
         elseif d.virt_text and d.virt_text[1][1] == '◇ Excalidraw drawing' then
            anchor = m[2]
         end
      end
      return hidden, anchor
   end
   vim.b[buf].tektite_mode = 'reading'
   render.refresh(buf)
   local hidden, anchor = marks()
   eq(anchor, 6)
   eq(hidden, #lines - 1)
   -- A motion onto a hidden line puts the cursor back on the anchor, so the
   -- preview doesn't scroll away.
   render.attach(buf, v)
   vim.api.nvim_set_current_buf(buf)
   vim.api.nvim_win_set_cursor(0, { #lines, 0 })
   vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
   eq(vim.api.nvim_win_get_cursor(0)[1], 7)
   vim.b[buf].tektite_mode = 'editing'
   render.refresh(buf)
   hidden, anchor = marks()
   eq(anchor, nil)
   eq(hidden, 0)
   vim.api.nvim_win_set_cursor(0, { #lines, 0 })
   vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
   eq(vim.api.nvim_win_get_cursor(0)[1], #lines)
   vim.api.nvim_buf_delete(buf, { force = true })
end)

if vim.fn.executable('excalidraw') == 1 then
   test('excalidraw: renders with the CLI', function()
      local sketch = v.root .. '/Excalidraw/Sketch.excalidraw.md'
      local got
      ex.render(sketch, 'dark', function(png, err) got = { png = png, err = err } end)
      truthy(vim.wait(60000, function() return got ~= nil end, 50), 'render finished')
      truthy(got.png, vim.inspect(got.err))
      local f = assert(io.open(got.png, 'rb'))
      eq(f:read(8):sub(2, 4), 'PNG')
      f:close()
   end)
end

-- Capture context menus instead of showing them.
local function capture_menu(fn)
   local mouse = require('tektite.mouse')
   local orig = mouse.popup
   local got
   mouse.popup = function(items) got = items end
   local ok, err = pcall(fn)
   mouse.popup = orig
   if not ok then
      error(err, 0)
   end
   return got or {}
end
local function labels(items)
   return vim.tbl_map(function(i) return i == '-' and '-' or i[1] end, items)
end
local function pick(items, label)
   for _, i in ipairs(items) do
      if i ~= '-' and i[1] == label then
         return i[2]
      end
   end
   error('no menu item ' .. label .. ' in ' .. vim.inspect(labels(items)))
end
-- Pretend the mouse is over `win` at buffer line `line`.
local function with_mouse(pos, fn)
   local mouse = require('tektite.mouse')
   local orig_over, orig_pos = mouse.over_text, vim.fn.getmousepos
   mouse.over_text = function() return pos end
   vim.fn.getmousepos = function() return pos or { winid = 0, line = 0 } end
   local ok, err = pcall(fn)
   mouse.over_text, vim.fn.getmousepos = orig_over, orig_pos
   if not ok then
      error(err, 0)
   end
end
local function mapped(lhs)
   return vim.fn.maparg(lhs, 'n', false, true).callback
end

test('mouse: menu definition and run', function()
   local mouse = require('tektite.mouse')
   local ran
   mouse.define({ { 'Open in split', function() ran = 'split' end }, '-', { 'A.b & c|d', function() ran = 'odd' end } })
   local m = vim.fn.menu_get(']Tektite')[1]
   eq(#m.submenus, 3, vim.inspect(m))
   eq(m.submenus[1].name, 'Open in split')
   mouse.run(3)
   eq(ran, 'odd')
   mouse.run(1)
   eq(ran, 'split')
end)

test('mouse: explorer menu, reveal, header click', function()
   local explorer = require('tektite.explorer')
   ws:open_explorer(true)
   explorer.render(ws)
   local function row_of(rel)
      for l, r in pairs(ws.ex.rows) do
         if r.rel == rel then
            return l
         end
      end
   end
   vim.api.nvim_win_set_cursor(ws.explorer, { row_of('Welcome.md'), 0 })
   local items = capture_menu(function() explorer.context_menu(ws) end)
   truthy(vim.tbl_contains(labels(items), 'Open in vertical split'), vim.inspect(labels(items)))
   pick(items, 'Copy wikilink')()
   eq(vim.fn.getreg('"'), '[[Welcome]]')
   vim.api.nvim_win_set_cursor(ws.explorer, { row_of('Projects'), 0 })
   items = capture_menu(function() explorer.context_menu(ws) end)
   eq(labels(items)[1], 'Expand')
   pick(items, 'Expand')()
   truthy(ws.ex.expanded['Projects'], 'expanded from the menu')
   -- A release after a header click leaves the folder alone.
   vim.api.nvim_win_set_cursor(ws.explorer, { row_of('Projects'), 0 })
   with_mouse(nil, mapped('<LeftRelease>'))
   truthy(ws.ex.expanded['Projects'], 'header click did not fold')
   with_mouse({ winid = ws.explorer, line = row_of('Projects') }, mapped('<LeftRelease>'))
   truthy(not ws.ex.expanded['Projects'], 'click folded')
   vim.api.nvim_set_current_win(ws:main_win())
   local nested
   for rel in pairs(ws.vault.files) do
      nested = nested or (rel:match('^Projects/.+%.md$') and rel)
   end
   explorer.reveal(ws, nested)
   eq(vim.api.nvim_get_current_win(), ws.explorer)
   eq(ws.ex.rows[vim.api.nvim_win_get_cursor(0)[1]].rel, nested)
   ws.ex.expanded['Projects'] = nil
   explorer.render(ws)
   vim.api.nvim_set_current_win(ws:main_win())
end)

test('mouse: panel tag click and menu', function()
   local panel = require('tektite.panel')
   ws:open_panel(true)
   panel.show(ws, 'tags')
   local lnum
   for l, r in pairs(ws.pn.rows) do
      if r.kind == 'tag' and r.tag == 'tag/sub' then
         lnum = l
      end
   end
   truthy(lnum, 'tag row')
   vim.api.nvim_set_current_win(ws.panel)
   vim.api.nvim_win_set_cursor(ws.panel, { lnum, 0 })
   with_mouse({ winid = ws.panel, line = lnum }, mapped('<LeftRelease>'))
   truthy(ws.pn.open_tags['tag/sub'], 'opened by a click')
   local items = capture_menu(function() panel.context_menu(ws) end)
   eq(labels(items), { 'Collapse', 'Search #tag/sub' })
   pick(items, 'Collapse')()
   truthy(not ws.pn.open_tags['tag/sub'], 'closed from the menu')
   panel.show(ws, 'outline')
   vim.api.nvim_set_current_win(ws:main_win())
end)

test('mouse: reading-mode click, link menu', function()
   local note = require('tektite.note')
   local mouse = require('tektite.mouse')
   ws:open_note('Welcome.md')
   local buf = vim.api.nvim_get_current_buf()
   local win = vim.api.nvim_get_current_win()
   note.set_mode(buf, 'reading')
   local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   local task, link
   for i, l in ipairs(lines) do
      task = task or (l == '- [ ] task one' and i)
      link = link or (l:match('^See %[%[') and i)
   end
   -- A click on the checkbox toggles the task; on the text it does not.
   vim.api.nvim_win_set_cursor(win, { task, 0 })
   with_mouse({ winid = win, line = task }, note.click)
   eq(vim.api.nvim_buf_get_lines(buf, task - 1, task, false)[1], '- [x] task one')
   vim.api.nvim_win_set_cursor(win, { task, 8 })
   with_mouse({ winid = win, line = task }, note.click)
   eq(vim.api.nvim_buf_get_lines(buf, task - 1, task, false)[1], '- [x] task one')
   vim.api.nvim_win_set_cursor(win, { task, 0 })
   with_mouse({ winid = win, line = task }, note.click)
   eq(vim.api.nvim_buf_get_lines(buf, task - 1, task, false)[1], '- [ ] task one')
   -- The link menu, and no menu off a link.
   local target = lines[link]:match('^See %[%[([^%]|#]+)')
   local col = 6
   vim.api.nvim_win_set_cursor(win, { link, col })
   local handlers = mouse.handlers(buf)
   local items = capture_menu(function() handlers.right() end)
   eq(labels(items), { 'Open link', 'Open link in vertical split', 'Open link in split', '-', 'Copy link target' })
   vim.api.nvim_win_set_cursor(win, { link, 0 })
   local declined
   capture_menu(function() declined = handlers.right() end)
   eq(declined, false)
   -- Editing mode: a click only places the cursor.
   note.set_mode(buf, 'editing')
   vim.api.nvim_win_set_cursor(win, { link, col })
   with_mouse({ winid = win, line = link }, note.click)
   eq(vim.api.nvim_get_current_buf(), buf)
   note.set_mode(buf, 'reading')
   with_mouse({ winid = win, line = link }, note.click)
   eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t:r'), target)
   vim.bo[buf].modified = false
end)

test('mouse: tab menu, close others', function()
   local tabs = require('tektite.tabs')
   ws:open_note('Projects/Plan.md')
   ws:open_note('Welcome.md')
   local keep = vim.api.nvim_get_current_buf()
   local items = capture_menu(function() _G.TektiteTabClick(keep, 1, 'r') end)
   eq(labels(items), { 'Close', 'Close others', '-', 'Reveal in explorer', 'Copy path', 'Copy wikilink' })
   truthy(#tabs.list(ws) > 1, 'several tabs')
   pick(items, 'Close others')()
   eq(tabs.list(ws), { keep })
end)

test('mouse: sidebar hints are clickable', function()
   local W = require('tektite.workspace')
   vim.g.statusline_winid = ws.explorer
   local bar = W.sidebar_status()
   local id = tonumber(bar:match('%%(%d+)@v:lua%.TektiteHintClick@%%#TektiteHintKey#s%%'))
   truthy(id, bar)
   local before = ws.ex.sort
   _G.TektiteHintClick(id, 1, 'l')
   truthy(ws.ex.sort ~= before, 'sorted')
   _G.TektiteHintClick(id, 1, 'r')
   eq(ws.ex.sort, before)
end)

test('mouse: graph menu and drag', function()
   local graph = require('tektite.graph').open(ws)
   for _ = 1, 200 do
      if not graph:step() then
         break
      end
   end
   graph:fit()
   graph:render()
   local node = graph.by_id['Welcome.md']
   truthy(node.cx, 'drawn')
   local items = capture_menu(function() graph:context_menu({ wincol = node.cx + 1, line = node.cy + 1 }) end)
   truthy(vim.tbl_contains(labels(items), 'Local graph of this note'), vim.inspect(labels(items)))
   pick(items, 'Local graph of this note')()
   eq(graph.root, 'Welcome.md')
   items = capture_menu(function() graph:context_menu({ wincol = 1, line = 1 }) end)
   truthy(vim.tbl_contains(labels(items), 'Global graph'), vim.inspect(labels(items)))
   local x, zoom = graph.cam.x, graph.cam.zoom
   local pos = { winid = graph.win, line = 1, wincol = 1, screenrow = 5, screencol = 10 }
   with_mouse(pos, mapped('<LeftMouse>'))
   with_mouse(vim.tbl_extend('force', pos, { screencol = 14 }), mapped('<LeftDrag>'))
   eq(graph.cam.x, x - 4 * 2 / zoom)
   with_mouse(pos, mapped('<LeftRelease>'))
   eq(graph.drag, nil)
   graph:close()
end)

test('code fences stay visible while editing', function()
   ws:open_note('Welcome.md')
   local buf = vim.api.nvim_get_current_buf()
   local win = vim.api.nvim_get_current_win()
   local note = require('tektite.note')
   local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   note.set_mode(buf, 'editing')
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'top', '', '```lua', 'local x = 1', '```', '', 'end' })
   vim.api.nvim_win_set_cursor(win, { 1, 0 })
   -- No ftplugin runs under -u NONE, so start the highlighter here.
   vim.treesitter.start(buf, 'markdown')
   local function height()
      vim.treesitter.get_parser(buf):parse(true)
      vim.cmd('redraw!')
      return vim.api.nvim_win_text_height(win, {}).all
   end
   eq(height(), 7, 'editing: both fences shown')
   note.set_mode(buf, 'reading')
   eq(height(), 5, 'reading: both fences hidden')
   note.set_mode(buf, 'editing')
   eq(height(), 7, 'editing again')
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, before)
   vim.cmd('silent! write')
   note.set_mode(buf, 'reading')
end)

io.write(string.format('\n%d passed, %d failed\n', passes, failures))
vim.fn.delete(vault_dir, 'rf')
os.exit(failures == 0 and 0 or 1)
