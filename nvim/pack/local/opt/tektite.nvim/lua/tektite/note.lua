-- tektite.note — behaviour of note buffers in a workspace: reading and
-- editing modes, following links, [[ completion, list continuation, tasks
-- and inline formatting.

local util = require('tektite.util')
local config = require('tektite.config')
local parse = require('tektite.parse')

local M = {}

local function ws_current()
   return require('tektite.workspace').current()
end

----------------------------------------------------------------------------
-- Modes
----------------------------------------------------------------------------

-- Window options for a note window, following the buffer's mode.
function M.apply_window(win, buf)
   if not vim.api.nvim_win_is_valid(win) then
      return
   end
   -- [0]: local to this window and buffer, so other files opened in the window
   -- do not inherit a note's display options.
   local wo = vim.wo[win][0]
   wo.conceallevel = 2
   wo.concealcursor = vim.b[buf].tektite_mode == 'reading' and 'nc' or ''
   wo.wrap = config.options.wrap
   wo.linebreak = config.options.wrap
   wo.breakindent = true
end

function M.set_mode(buf, mode)
   local changed = vim.b[buf].tektite_mode ~= mode
   vim.b[buf].tektite_mode = mode
   vim.bo[buf].modifiable = mode == 'editing'
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      M.apply_window(win, buf)
   end
   if changed then
      require('tektite.render').mode_changed(buf)
   end
   require('tektite.render').refresh(buf)
   -- A drawing file shows its preview in reading mode only.
   local ex = require('tektite.excalidraw')
   if ex.is_drawing(vim.api.nvim_buf_get_lines(buf, 0, 50, false), vim.api.nvim_buf_get_name(buf)) then
      ex.redraw(buf)
   end
   vim.cmd('redrawstatus')
end

function M.toggle_mode(buf)
   buf = buf or vim.api.nvim_get_current_buf()
   if vim.b[buf].tektite_mode == 'reading' then
      M.set_mode(buf, 'editing')
   else
      if vim.fn.mode() ~= 'n' then
         vim.cmd('stopinsert')
      end
      M.set_mode(buf, 'reading')
   end
end

----------------------------------------------------------------------------
-- Links
----------------------------------------------------------------------------

-- Line number of a heading or block id (^id) in a buffer.
function M.find_anchor(buf, heading, block)
   local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   if block then
      local pat = '%^' .. vim.pesc(block) .. '%s*$'
      for i, l in ipairs(lines) do
         if l:find(pat) then
            return i
         end
      end
   end
   if heading and heading ~= '' then
      if heading:sub(1, 1) == '^' then
         return M.find_anchor(buf, nil, heading:sub(2))
      end
      local want = heading:lower():gsub('%s+', ' ')
      -- Obsidian links nested headings as "A#B": match the last part.
      want = want:match('[^#]+$') or want
      want = vim.trim(want)
      for i, l in ipairs(lines) do
         local level, text = parse.heading(l)
         if level and vim.trim(text:lower():gsub('%s+', ' ')) == want then
            return i
         end
      end
   end
end

-- A footnote's definition: its line number and its text (the rest of the
-- line plus indented continuation lines), or nil.
function M.footnote_definition(buf, label)
   local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   local head = '[^' .. label .. ']:'
   for i, l in ipairs(lines) do
      if l:sub(1, #head) == head then
         local text = { vim.trim(l:sub(#head + 1)) }
         for j = i + 1, #lines do
            local cont = lines[j]:match('^    (.*)$') or lines[j]:match('^\t(.*)$')
            if not cont then
               break
            end
            text[#text + 1] = cont
         end
         return i, text
      end
   end
end

-- Line and column (0-based) of the first reference to a footnote.
function M.footnote_reference(buf, label)
   for i, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      for _, f in ipairs(parse.line_footnotes(l)) do
         if not f.def and not f.inline and f.label == label then
            return i, f.s - 1
         end
      end
   end
end

-- The footnote under the cursor, or nil.
local function footnote_under_cursor()
   local line = vim.api.nvim_get_current_line()
   local col = vim.api.nvim_win_get_cursor(0)[2] + 1
   for _, f in ipairs(parse.line_footnotes(line)) do
      if col >= f.s and col <= f.e then
         return f
      end
   end
end

-- Show the footnote under the cursor in a float. Returns false when there
-- is none.
function M.preview_footnote()
   local f = footnote_under_cursor()
   if not f then
      return false
   end
   local text
   if f.inline then
      text = { f.label }
   else
      local _, def = M.footnote_definition(0, f.label)
      text = def or { 'No definition for [^' .. f.label .. ']' }
   end
   vim.lsp.util.open_floating_preview(text, 'markdown', { focus_id = 'tektite_footnote', max_width = 80 })
   return true
end

-- The link, footnote, tag or URL under the cursor.
function M.under_cursor()
   local line = vim.api.nvim_get_current_line()
   local col = vim.api.nvim_win_get_cursor(0)[2] + 1
   local fn = footnote_under_cursor()
   if fn then
      return { kind = 'footnote', footnote = fn }
   end
   for _, l in ipairs(parse.line_links(line)) do
      if col >= l.s and col <= l.e then
         return { kind = 'link', link = l }
      end
   end
   for _, t in ipairs(parse.line_tags(line)) do
      if col >= t.s and col <= t.e then
         return { kind = 'tag', tag = t.tag }
      end
   end
   local init = 1
   while true do
      local s, e = line:find('%a[%w+.-]*://[^%s<>%)%]]+', init)
      if not s then
         break
      end
      if col >= s and col <= e then
         return { kind = 'url', url = line:sub(s, e) }
      end
      init = e + 1
   end
end

-- Open a link target from note `from_rel`: an existing note or file, or a
-- new note when the target does not exist yet.
function M.open_target(ws, target, heading, how, from_rel)
   local vault = ws.vault
   local block
   if heading and heading:sub(1, 1) == '^' then
      block = heading:sub(2)
      heading = nil
   end
   if target == '' then
      local buf = vim.api.nvim_get_current_buf()
      local lnum = M.find_anchor(buf, heading, block)
      if lnum then
         vim.cmd("normal! m'")
         vim.api.nvim_win_set_cursor(0, { lnum, 0 })
      end
      return
   end
   local rel = vault:resolve(target, from_rel)
   if rel then
      local f = vault.files[rel]
      if f and require('tektite.explorer').external[f.ext] then
         vim.ui.open(f.path)
         return
      end
      vim.cmd("normal! m'")
      ws:open_note(rel, { heading = heading, block = block, how = how })
      return
   end
   if target:match('%.[%w]+$') and not target:match('%.md$') then
      util.warn('No file named ' .. target .. ' in the vault')
      return
   end
   rel = vault:create_note(target, { from = from_rel })
   if rel then
      util.notify('Created ' .. rel)
      ws:open_note(rel, { how = how })
   end
end

-- Follow what is under the cursor. Returns false when there is nothing.
function M.follow(how)
   local ws = ws_current()
   local hit = M.under_cursor()
   if not ws or not hit then
      return false
   end
   local from_rel = ws.vault:rel(vim.api.nvim_buf_get_name(0))
   if hit.kind == 'link' then
      M.open_target(ws, hit.link.target, hit.link.heading, how, from_rel)
   elseif hit.kind == 'footnote' then
      -- A reference jumps to its definition, a definition back to the
      -- first reference; an inline footnote has nowhere to go.
      local f = hit.footnote
      local lnum, col
      if f.def then
         lnum, col = M.footnote_reference(0, f.label)
      elseif not f.inline then
         lnum = M.footnote_definition(0, f.label)
         col = 0
      end
      if f.inline then
         M.preview_footnote()
      elseif lnum then
         vim.cmd("normal! m'")
         vim.api.nvim_win_set_cursor(0, { lnum, col })
      else
         util.warn(f.def and ('Nothing refers to [^' .. f.label .. ']') or ('No definition for [^' .. f.label .. ']'))
      end
   elseif hit.kind == 'tag' then
      require('tektite.actions').search_tag(hit.tag)
   elseif hit.kind == 'url' then
      vim.ui.open(hit.url)
   end
   return true
end

----------------------------------------------------------------------------
-- Mouse
----------------------------------------------------------------------------

-- A left click in reading mode: on a task checkbox it toggles the task,
-- on a link, footnote, tag or URL it follows it.
function M.click()
   if vim.b.tektite_mode ~= 'reading' then
      return
   end
   local pos = require('tektite.mouse').over_text()
   if not pos or pos.winid ~= vim.api.nvim_get_current_win() then
      return
   end
   -- The checkbox ("- [ ]") is drawn as one icon over its first column.
   local ind = vim.api.nvim_get_current_line():match('^(%s*)[-*+] %[.%]')
   local col = vim.api.nvim_win_get_cursor(0)[2]
   if ind and col >= #ind and col < #ind + 5 then
      M.toggle_task()
      return
   end
   M.follow()
end

-- Right click: a menu for the link or tag under the mouse; elsewhere
-- Neovim's own menu.
local function context_menu()
   local hit = M.under_cursor()
   local mouse = require('tektite.mouse')
   if hit and hit.kind == 'link' then
      local items = {
         { 'Open link', function() M.follow() end },
         { 'Open link in vertical split', function() M.follow('vsplit') end },
         { 'Open link in split', function() M.follow('split') end },
      }
      if hit.link.target ~= '' then
         items[#items + 1] = '-'
         items[#items + 1] = { 'Copy link target', function() mouse.copy(hit.link.target) end }
      end
      mouse.popup(items)
   elseif hit and hit.kind == 'tag' then
      mouse.popup({ { 'Search #' .. hit.tag, function() M.follow() end } })
   else
      return false
   end
end

require('tektite.mouse').register_notes({
   right = context_menu,
   middle = function()
      local hit = M.under_cursor()
      if not (hit and hit.kind == 'link') then
         return false
      end
      M.follow('vsplit')
   end,
   ctrl = function() M.follow() end,
})

----------------------------------------------------------------------------
-- Editing helpers
----------------------------------------------------------------------------

local function keys(s)
   return vim.keycode(s)
end

local list_patterns = {
   { pat = '^(%s*)([-*+]) %[.%] ?(.*)$', next = function(ind, b) return ind .. b .. ' [ ] ' end },
   { pat = '^(%s*)([-*+]) (.*)$', next = function(ind, b) return ind .. b .. ' ' end },
   {
      pat = '^(%s*)(%d+)([.)]) (.*)$',
      next = function(ind, n, d) return ind .. (tonumber(n) + 1) .. d .. ' ' end,
      ordered = true,
   },
}

local function list_item(line)
   for _, p in ipairs(list_patterns) do
      local caps = { line:match(p.pat) }
      if #caps > 0 then
         local rest = caps[#caps]
         return p, caps, rest
      end
   end
end

-- What <CR> should do at byte column `col` of `line`: { marker = text to
-- start the next line with }, { clear = true } to end the list (the item
-- is empty), or nil for a plain newline.
function M.cr_plan(line, col)
   local before = line:sub(1, col)
   local p, caps, rest = list_item(line)
   if p and #before >= #line - #rest then
      if vim.trim(rest) == '' and col >= #line then
         return { clear = true }
      end
      if p.ordered then
         return { marker = p.next(caps[1], caps[2], caps[3]) }
      end
      return { marker = p.next(caps[1], caps[2]) }
   end
   local quote = before:match('^(%s*>+%s?)')
   if quote then
      if vim.trim(line):match('^>+$') and col >= #line then
         return { clear = true }
      end
      return { marker = (quote:gsub('%s+$', '')) .. ' ' }
   end
end

local function feed(k)
   vim.api.nvim_feedkeys(k, 'ni', false)
end

-- <CR> in Insert mode: continue lists, tasks and quotes; on an empty item
-- end the list instead. The buffer is edited directly so 'autoindent',
-- 'formatoptions' and 'backspace' cannot interfere.
function M.cr()
   if vim.fn.pumvisible() == 1 then
      feed(keys(vim.fn.complete_info({ 'selected' }).selected >= 0 and '<C-y>' or '<C-e><CR>'))
      return
   end
   local buf = vim.api.nvim_get_current_buf()
   local row, col = unpack(vim.api.nvim_win_get_cursor(0))
   local line = vim.api.nvim_get_current_line()
   local plan = M.cr_plan(line, col)
   if not plan then
      if _G.MiniPairs and MiniPairs.cr then
         feed(MiniPairs.cr())
      else
         feed(keys('<CR>'))
      end
      return
   end
   if plan.clear then
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { '' })
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      return
   end
   vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { line:sub(1, col), plan.marker .. line:sub(col + 1) })
   vim.api.nvim_win_set_cursor(0, { row + 1, #plan.marker })
end

-- <Tab>/<S-Tab> in Insert mode: nest or unnest a list item.
function M.tab(back)
   if vim.fn.pumvisible() == 1 then
      return keys(back and '<C-p>' or '<C-n>')
   end
   if list_item(vim.api.nvim_get_current_line()) then
      return keys(back and '<C-d>' or '<C-t>')
   end
   return keys(back and '<S-Tab>' or '<Tab>')
end

function M.toggle_task()
   local line = vim.api.nvim_get_current_line()
   local new
   local ind, b, box, rest = line:match('^(%s*)([-*+]) %[(.)%](.*)$')
   if ind then
      new = ind .. b .. ' [' .. (box == ' ' and 'x' or ' ') .. ']' .. rest
   else
      local i2, b2, r2 = line:match('^(%s*)([-*+]) (.*)$')
      if i2 then
         new = i2 .. b2 .. ' [ ] ' .. r2
      else
         local i3, r3 = line:match('^(%s*)(.*)$')
         new = i3 .. '- [ ] ' .. r3
      end
   end
   local buf = vim.api.nvim_get_current_buf()
   local was = vim.bo[buf].modifiable
   vim.bo[buf].modifiable = true
   vim.api.nvim_set_current_line(new)
   vim.bo[buf].modifiable = was
end

-- Wrap the Visual selection with `left` and `right`. With `insert_after`,
-- end in Insert mode just before the closing text (for [text]()).
function M.wrap_selection(left, right, insert_after)
   local mode = vim.fn.mode()
   local s = vim.fn.getpos('v')
   local e = vim.fn.getpos('.')
   vim.cmd('normal! ' .. keys('<Esc>'))
   local srow, scol, erow, ecol = s[2], s[3], e[2], e[3]
   if srow > erow or (srow == erow and scol > ecol) then
      srow, scol, erow, ecol = erow, ecol, srow, scol
   end
   local buf = vim.api.nvim_get_current_buf()
   if vim.b[buf].tektite_mode == 'reading' then
      M.set_mode(buf, 'editing')
   end
   if mode == 'V' then
      scol = 1
      ecol = #vim.api.nvim_buf_get_lines(buf, erow - 1, erow, false)[1]
   else
      -- Include the whole last character (it may be multibyte).
      local eline = vim.api.nvim_buf_get_lines(buf, erow - 1, erow, false)[1]
      local ch = eline:sub(ecol):match('^[%z\1-\127\194-\244][\128-\191]*') or ''
      ecol = ecol + math.max(#ch, 1) - 1
      ecol = math.min(ecol, #eline)
   end
   vim.api.nvim_buf_set_text(buf, erow - 1, ecol, erow - 1, ecol, { right })
   vim.api.nvim_buf_set_text(buf, srow - 1, scol - 1, srow - 1, scol - 1, { left })
   if insert_after then
      local offset = srow == erow and #left or 0
      vim.api.nvim_win_set_cursor(0, { erow, ecol + offset + #right - 1 })
      vim.cmd('startinsert')
   end
end

----------------------------------------------------------------------------
-- [[ completion
----------------------------------------------------------------------------

local function link_context()
   local line = vim.api.nvim_get_current_line()
   local col = vim.api.nvim_win_get_cursor(0)[2]
   local before = line:sub(1, col)
   local start, query = before:match('()%[%[([^%[%]|]*)$')
   return start, query
end

function M.complete_link(buf)
   local ws = ws_current()
   if not ws then
      return
   end
   local start, query = link_context()
   vim.b[buf].minicompletion_disable = start ~= nil
   if not start then
      return
   end
   local vault = ws.vault
   local from_rel = vault:rel(vim.api.nvim_buf_get_name(buf))
   local items = {}
   local note_part, head = query:match('^(.-)#(.*)$')
   if note_part then
      local rel = note_part == '' and from_rel or vault:resolve(note_part, from_rel)
      local note = rel and vault:note(rel)
      for _, h in ipairs(note and note.headings or {}) do
         items[#items + 1] = { word = note_part .. '#' .. h.text, abbr = h.text, menu = string.rep('#', h.level), user_data = { tektite = true } }
      end
      if head ~= '' then
         items = vim.fn.matchfuzzy(items, head, { key = 'abbr' })
      end
   else
      for _, f in ipairs(vault:notes()) do
         local text = vault:link_text(f.rel)
         local folder = util.dirname_rel(f.rel)
         items[#items + 1] = { word = text, abbr = util.stem(f.rel), menu = folder ~= '' and folder or nil, user_data = { tektite = true }, mtime = f.mtime }
         for _, a in ipairs(f.note and f.note.aliases or {}) do
            items[#items + 1] = { word = text .. '|' .. a, abbr = a, menu = '→ ' .. util.stem(f.rel), user_data = { tektite = true }, mtime = f.mtime }
         end
      end
      for rel, f in pairs(vault.files) do
         if f.ext ~= 'md' then
            items[#items + 1] = { word = vault:link_text(rel), abbr = util.basename(rel), menu = 'file', user_data = { tektite = true }, mtime = 0 }
         end
      end
      if query ~= '' then
         items = vim.fn.matchfuzzy(items, query, { key = 'abbr', limit = 50 })
      else
         table.sort(items, function(a, b) return a.mtime > b.mtime end)
         items = vim.list_slice(items, 1, 50)
      end
      for _, it in ipairs(items) do
         it.mtime = nil
      end
   end
   if #items > 0 then
      vim.fn.complete(start + 2, items)
   end
end

-- After a link completion, step past (or add) the closing ]].
local function after_complete()
   local item = vim.v.completed_item
   if type(item) ~= 'table' or type(item.user_data) ~= 'table' or not item.user_data.tektite then
      return
   end
   vim.schedule(function()
      local line = vim.api.nvim_get_current_line()
      local row, col = unpack(vim.api.nvim_win_get_cursor(0))
      if line:sub(col + 1, col + 2) == ']]' then
         vim.api.nvim_win_set_cursor(0, { row, col + 2 })
      else
         vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { ']]' })
         vim.api.nvim_win_set_cursor(0, { row, col + 2 })
      end
   end)
end

----------------------------------------------------------------------------
-- Attaching
----------------------------------------------------------------------------

local insert_keys = { 'i', 'a', 'I', 'A', 'o', 'O' }

function M.attach(buf, vault)
   if vim.b[buf].tektite_root == vault.root then
      return
   end
   vim.b[buf].tektite_root = vault.root
   local opts = config.options
   local actions = require('tektite.actions')
   actions.map_scope(buf, 'global')
   actions.map_scope(buf, 'note')
   actions.map_scope(buf, 'insert')

   -- In reading mode, the usual Insert-mode keys switch to editing first.
   for _, k in ipairs(insert_keys) do
      vim.keymap.set('n', k, function()
         if vim.b[buf].tektite_mode == 'reading' then
            M.set_mode(buf, 'editing')
         end
         vim.api.nvim_feedkeys((vim.v.count > 0 and tostring(vim.v.count) or '') .. k, 'ni', false)
      end, { buffer = buf, desc = 'Edit (leaves reading mode)' })
   end

   local mouse = require('tektite.mouse')
   mouse.map(buf)
   if mouse.enabled() then
      vim.keymap.set('n', '<LeftRelease>', M.click, { buffer = buf, desc = 'Follow link / toggle task (reading)' })
   end

   local ed = opts.editing
   if ed.list_continuation then
      vim.keymap.set('i', '<CR>', M.cr, { buffer = buf, desc = 'Continue list' })
   end
   if ed.list_indent then
      vim.keymap.set('i', '<Tab>', function() return M.tab(false) end, { buffer = buf, expr = true, replace_keycodes = false, desc = 'Nest list item' })
      vim.keymap.set('i', '<S-Tab>', function() return M.tab(true) end, { buffer = buf, expr = true, replace_keycodes = false, desc = 'Unnest list item' })
   end
   if ed.visual_format then
      vim.keymap.set('x', '<C-b>', function() M.wrap_selection('**', '**') end, { buffer = buf, desc = 'Bold' })
      vim.keymap.set('x', '<C-i>', function() M.wrap_selection('*', '*') end, { buffer = buf, desc = 'Italic' })
      vim.keymap.set('x', '<C-k>', function() M.wrap_selection('[', ']()', true) end, { buffer = buf, desc = 'Link' })
   end

   local group = vim.api.nvim_create_augroup('tektite.note.' .. buf, { clear = true })
   if ed.link_completion then
      pcall(function() vim.bo[buf].completeopt = 'menuone,noinsert' end)
      vim.api.nvim_create_autocmd('TextChangedI', {
         group = group,
         buffer = buf,
         callback = function() M.complete_link(buf) end,
      })
      vim.api.nvim_create_autocmd('CompleteDone', { group = group, buffer = buf, callback = after_complete })
      vim.api.nvim_create_autocmd('InsertLeave', {
         group = group,
         buffer = buf,
         callback = function() vim.b[buf].minicompletion_disable = nil end,
      })
   end
   vim.api.nvim_create_autocmd('BufWritePost', {
      group = group,
      buffer = buf,
      callback = function()
         local v = require('tektite.vault').for_path(vim.api.nvim_buf_get_name(buf))
         if v then
            v:update_from_buffer(buf)
         end
      end,
   })
   if opts.auto_save then
      vim.api.nvim_create_autocmd({ 'BufLeave', 'FocusLost' }, {
         group = group,
         buffer = buf,
         callback = function()
            if vim.bo[buf].modified and vim.bo[buf].buftype == '' and vim.api.nvim_buf_get_name(buf) ~= '' then
               vim.api.nvim_buf_call(buf, function() vim.cmd('silent! update') end)
            end
         end,
      })
   end

   M.set_mode(buf, opts.default_mode == 'reading' and 'reading' or 'editing')
   require('tektite.render').attach(buf, vault)
   -- Image plugins may have scanned the buffer before it was a note; now
   -- drawing embeds resolve.
   require('tektite.excalidraw').redraw(buf)
end

return M
