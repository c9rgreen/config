-- tektite.explorer — the file tree in the left sidebar.

local util = require('tektite.util')
local config = require('tektite.config')
local icons = require('tektite.icons')
local state = require('tektite.state')
local mouse = require('tektite.mouse')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.explorer')

local sorts = { 'modified_desc', 'modified_asc', 'created_desc', 'created_asc', 'name_asc', 'name_desc' }
local sort_labels = {
   modified_desc = 'modified ↓',
   modified_asc = 'modified ↑',
   created_desc = 'created ↓',
   created_asc = 'created ↑',
   name_asc = 'name A→Z',
   name_desc = 'name Z→A',
}

-- Files that open in another application rather than in Neovim.
local external = {
   png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true, svg = true, avif = true,
   pdf = true, mp3 = true, wav = true, m4a = true, ogg = true, flac = true, mp4 = true, mov = true,
   webm = true, mkv = true, canvas = true, drawio = true, docx = true, xlsx = true, pptx = true,
}
M.external = external

local function ex(ws)
   if not ws.ex then
      local st = state.vault(ws.vault.root)
      ws.ex = {
         expanded = st.expanded,
         sort = st.sort or config.options.explorer.sort,
         filter = nil,
         rows = {},
      }
   end
   return ws.ex
end

local function compare(sort)
   local key, dir = sort:match('^(%w+)_(%w+)$')
   return function(a, b)
      local va, vb
      if key == 'modified' then
         va, vb = a.mtime or 0, b.mtime or 0
      elseif key == 'created' then
         va, vb = a.ctime or 0, b.ctime or 0
      else
         va, vb = a.label:lower(), b.label:lower()
      end
      if va == vb then
         return a.label:lower() < b.label:lower()
      end
      if dir == 'asc' then
         return va < vb
      end
      return va > vb
   end
end

-- Build the folder tree: dir rel -> { dirs = {name...}, files = {file...} }.
local function tree(vault, filter)
   local nodes = { [''] = { dirs = {}, files = {} } }
   local function node(rel)
      if not nodes[rel] then
         nodes[rel] = { dirs = {}, files = {} }
         local parent = util.dirname_rel(rel)
         local pn = node(parent)
         pn.dirs[#pn.dirs + 1] = rel
      end
      return nodes[rel]
   end
   local q = filter and filter:lower()
   local show_att = config.options.explorer.show_attachments
   for rel, f in pairs(vault.files) do
      if (f.ext == 'md' or show_att) and (not q or rel:lower():find(q, 1, true)) then
         local n = node(util.dirname_rel(rel))
         n.files[#n.files + 1] = f
      end
   end
   if not q then
      for rel in pairs(vault.dirs or {}) do
         node(rel)
      end
   end
   return nodes
end

function M.buffer(ws)
   local e = ex(ws)
   if e.buf and vim.api.nvim_buf_is_valid(e.buf) then
      return e.buf
   end
   local buf = vim.api.nvim_create_buf(false, true)
   e.buf = buf
   vim.api.nvim_buf_set_name(buf, 'tektite://' .. ws.vault.name .. '/explorer/' .. ws.tab)
   vim.bo[buf].buftype = 'nofile'
   vim.bo[buf].bufhidden = 'hide'
   vim.bo[buf].swapfile = false
   vim.bo[buf].modifiable = false
   vim.bo[buf].filetype = 'tektiteexplorer'
   M.set_keys(ws, buf)
   return buf
end

function M.render(ws)
   local e = ex(ws)
   if not e.buf or not vim.api.nvim_buf_is_valid(e.buf) then
      return
   end
   local vault = ws.vault
   local nodes = tree(vault, e.filter)
   local cmp = compare(e.sort)
   local current = ws:current_rel()
   local lines, marks, rows = {}, {}, {}
   local cur_line

   local guides = config.options.explorer.indent_guides

   local function add(text, row, hls)
      lines[#lines + 1] = text
      rows[#lines] = row
      -- hls may have a nil first entry (no guide at the top level).
      for _, h in pairs(hls or {}) do
         marks[#marks + 1] = { #lines - 1, h[1], h[2], h[3] }
      end
   end

   local function walk(rel, depth)
      local n = nodes[rel]
      local dirs = vim.deepcopy(n.dirs)
      table.sort(dirs, function(a, b) return a:lower() < b:lower() end)
      -- One guide per level, under the fold marker of each open ancestor.
      local indent = string.rep(guides and '│ ' or '  ', depth)
      local guide_hl = guides and depth > 0 and { 0, #indent, 'TektiteIndentGuide' } or nil
      for _, d in ipairs(dirs) do
         local open = e.filter ~= nil or e.expanded[d]
         local marker = open and '▼ ' or '▶ '
         local label = util.basename(d)
         local hls = { guide_hl, { #indent, #indent + #marker, 'TektiteMarker' } }
         local prefix = indent .. marker
         local icon, icon_hl = icons.dir(d)
         if icon then
            hls[#hls + 1] = { #prefix, #prefix + #icon, icon_hl }
            prefix = prefix .. icon .. ' '
         end
         local text = prefix .. label
         hls[#hls + 1] = { #prefix, #text, 'TektiteFolder' }
         add(text, { kind = 'dir', rel = d, depth = depth }, hls)
         if open then
            walk(d, depth + 1)
         end
      end
      local files = {}
      for _, f in ipairs(n.files) do
         files[#files + 1] = {
            f = f,
            label = f.ext == 'md' and util.stem(f.rel) or util.basename(f.rel),
            mtime = f.mtime,
            ctime = f.ctime,
         }
      end
      table.sort(files, cmp)
      for _, item in ipairs(files) do
         local f = item.f
         local marker, marker_hl = icons.file(f.rel)
         -- An icon sits under its sibling folders' icons, past the fold
         -- marker column; without icons the dot takes that column.
         local pad = indent
         if marker then
            pad = pad .. '  '
            marker = marker .. ' '
         else
            marker, marker_hl = f.ext == 'md' and '· ' or '◦ ', 'TektiteMarker'
         end
         local text = pad .. marker .. item.label
         local group = f.rel == current and 'TektiteCurrent' or (f.ext == 'md' and 'TektiteNote' or 'TektiteAttachment')
         add(text, { kind = 'file', rel = f.rel, depth = depth }, {
            guide_hl,
            { #pad, #pad + #marker, marker_hl },
            { #pad + #marker, #text, group },
         })
         if f.rel == current then
            cur_line = #lines
         end
      end
   end
   walk('', 0)
   if #lines == 0 then
      add(e.filter and ('  no match for “' .. e.filter .. '”') or '  (empty vault)', { kind = 'none' }, { { 0, -1, 'Comment' } })
   end
   e.rows = rows

   local buf = e.buf
   vim.bo[buf].modifiable = true
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   for _, m in ipairs(marks) do
      local end_col = m[3] == -1 and #lines[m[1] + 1] or m[3]
      vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = end_col, hl_group = m[4] })
   end

   if ws:valid(ws.explorer) then
      local bar = require('tektite.bar')
      local name = vault.name:gsub('%%', '%%%%')
      local title = bar.enabled() and (bar.head(name) .. '%#TektiteBarDim# ' .. sort_labels[e.sort])
         or (' ' .. name .. '  %#TektiteHint#' .. sort_labels[e.sort])
      if e.filter then
         title = title .. '  /' .. e.filter:gsub('%%', '%%%%')
      end
      -- The whole header is a click target that changes the sort.
      vim.wo[ws.explorer].winbar = string.format('%%%d@v:lua.TektiteExplorerSortClick@%%#TektitePanelTitle#%s%%X', ws.explorer, title)
      -- Keep the current note in view when the explorer is not focused.
      if cur_line and vim.api.nvim_get_current_win() ~= ws.explorer then
         pcall(vim.api.nvim_win_set_cursor, ws.explorer, { cur_line, 0 })
      end
   end
end

local function row_at_cursor(ws)
   local e = ex(ws)
   local lnum = vim.api.nvim_win_get_cursor(0)[1]
   return e.rows[lnum], lnum
end

local function goto_rel(ws, rel)
   local e = ex(ws)
   for lnum, row in pairs(e.rows) do
      if row.rel == rel then
         pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
         return
      end
   end
end

local function save_expanded(ws)
   state.set(ws.vault.root, 'expanded', ex(ws).expanded)
end

local function open_file(ws, rel, how)
   local f = ws.vault.files[rel]
   if f and external[f.ext] then
      vim.ui.open(f.path)
      return
   end
   ws:open_note(rel, { how = how })
end

function M.activate(ws, how)
   local row = row_at_cursor(ws)
   if not row then
      return
   end
   local e = ex(ws)
   if row.kind == 'dir' then
      if e.filter then
         return
      end
      e.expanded[row.rel] = not e.expanded[row.rel] or nil
      save_expanded(ws)
      M.render(ws)
      goto_rel(ws, row.rel)
   elseif row.kind == 'file' then
      open_file(ws, row.rel, how)
   end
end

function M.expand(ws)
   local row = row_at_cursor(ws)
   if not row then
      return
   end
   if row.kind == 'dir' then
      local e = ex(ws)
      if not e.expanded[row.rel] then
         e.expanded[row.rel] = true
         save_expanded(ws)
         M.render(ws)
         goto_rel(ws, row.rel)
      end
   else
      M.activate(ws)
   end
end

function M.collapse(ws)
   local row = row_at_cursor(ws)
   if not row then
      return
   end
   local e = ex(ws)
   if row.kind == 'dir' and e.expanded[row.rel] then
      e.expanded[row.rel] = nil
   else
      local parent = util.dirname_rel(row.rel)
      if parent == '' then
         return
      end
      e.expanded[parent] = nil
      row = { rel = parent }
   end
   save_expanded(ws)
   M.render(ws)
   goto_rel(ws, row.rel)
end

function M.set_all(ws, open)
   local e = ex(ws)
   for k in pairs(e.expanded) do
      e.expanded[k] = nil
   end
   if open then
      for rel in pairs(ws.vault.dirs or {}) do
         e.expanded[rel] = true
      end
   end
   save_expanded(ws)
   M.render(ws)
end

-- Step through the sort orders: forward by default, back when `step` is -1.
function M.cycle_sort(ws, step)
   local e = ex(ws)
   local idx = 1
   for i, s in ipairs(sorts) do
      if s == e.sort then
         idx = i
      end
   end
   e.sort = sorts[(idx - 1 + (step or 1)) % #sorts + 1]
   state.set(ws.vault.root, 'sort', e.sort)
   M.render(ws)
   util.notify('Explorer sorted by ' .. sort_labels[e.sort])
end

-- Winbar click: left click steps the sort forward, right click back. `win`
-- is the explorer window, as a click may not focus it.
function _G.TektiteExplorerSortClick(win, _, button)
   local ws = require('tektite.workspace').for_win(win)
   if ws and (button == 'l' or button == 'r') then
      M.cycle_sort(ws, button == 'r' and -1 or 1)
   end
end

-- Live filter by name: the tree narrows as you type.
function M.filter(ws)
   local e = ex(ws)
   local before = e.filter
   local group = vim.api.nvim_create_augroup('tektite.explorer.filter', { clear = true })
   vim.api.nvim_create_autocmd('CmdlineChanged', {
      group = group,
      callback = function()
         if vim.fn.getcmdtype() == '@' then
            local text = vim.fn.getcmdline()
            e.filter = text ~= '' and text or nil
            M.render(ws)
            vim.cmd('redraw')
         end
      end,
   })
   local ok, text = pcall(vim.fn.input, { prompt = 'Filter: ', default = before or '', cancelreturn = '\0' })
   vim.api.nvim_del_augroup_by_id(group)
   if not ok or text == '\0' then
      e.filter = before
   else
      e.filter = text ~= '' and text or nil
   end
   M.render(ws)
   -- Land on the first file.
   for lnum, row in pairs(e.rows) do
      if row.kind == 'file' and (lnum == 1 or not e.rows[lnum - 1] or e.rows[lnum - 1].kind ~= 'file') then
         pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
         break
      end
   end
end

function M.clear_filter(ws)
   local e = ex(ws)
   if e.filter then
      e.filter = nil
      M.render(ws)
   end
end

-- Folder for new items: the folder under the cursor, or the folder of the
-- file under the cursor.
local function target_folder(ws)
   local row = row_at_cursor(ws)
   if not row or row.kind == 'none' then
      return ''
   end
   if row.kind == 'dir' then
      return row.rel
   end
   return util.dirname_rel(row.rel)
end

function M.new_note(ws)
   local folder = target_folder(ws)
   vim.ui.input({ prompt = 'New note in /' .. folder .. ': ' }, function(name)
      if not name or vim.trim(name) == '' then
         return
      end
      local rel = ws.vault:create_note((folder ~= '' and (folder .. '/') or '') .. vim.trim(name), { exact = true })
      if rel then
         if folder ~= '' then
            ex(ws).expanded[folder] = true
            save_expanded(ws)
         end
         ws:open_note(rel)
      end
   end)
end

function M.new_folder(ws)
   local folder = target_folder(ws)
   vim.ui.input({ prompt = 'New folder in /' .. folder .. ': ' }, function(name)
      if not name or vim.trim(name) == '' then
         return
      end
      local rel = util.clean_rel((folder ~= '' and (folder .. '/') or '') .. vim.trim(name))
      vim.fn.mkdir(ws.vault:path(rel), 'p')
      ws.vault.dirs[rel] = true
      if folder ~= '' then
         ex(ws).expanded[folder] = true
      end
      save_expanded(ws)
      M.render(ws)
      goto_rel(ws, rel)
   end)
end

local function copy_path(row)
   if row and row.rel then
      mouse.copy(row.rel)
   end
end

local function copy_link(ws, row)
   if row and row.kind == 'file' then
      mouse.copy('[[' .. ws.vault:link_text(row.rel) .. ']]')
   end
end

local function open_system(ws, row)
   if row and row.rel then
      vim.ui.open(ws.vault:path(row.rel))
   end
end

-- Show `rel` in the explorer: open its folders, then put the cursor on it.
function M.reveal(ws, rel)
   local e = ex(ws)
   e.filter = nil
   local dir = util.dirname_rel(rel)
   while dir ~= '' do
      e.expanded[dir] = true
      dir = util.dirname_rel(dir)
   end
   save_expanded(ws)
   ws:open_explorer(true)
   M.render(ws)
   goto_rel(ws, rel)
end

-- The right-click menu for the row under the cursor.
function M.context_menu(ws)
   local row = row_at_cursor(ws)
   local ops = require('tektite.ops')
   local items = {}
   local function add(label, fn)
      items[#items + 1] = label == '-' and '-' or { label, fn }
   end
   if row and row.kind == 'file' then
      add('Open', function() open_file(ws, row.rel) end)
      add('Open in vertical split', function() open_file(ws, row.rel, 'vsplit') end)
      add('Open in split', function() open_file(ws, row.rel, 'split') end)
      add('Open in tab page', function() open_file(ws, row.rel, 'tab') end)
      add('-')
      add('Rename…', function() ops.rename_prompt(ws, row.rel) end)
      add('Move to folder…', function() ops.move_prompt(ws, row.rel) end)
      add('Delete', function() ops.delete(ws, row.rel) end)
      add('-')
      add('Copy path', function() copy_path(row) end)
      add('Copy wikilink', function() copy_link(ws, row) end)
      add('Open with system app', function() open_system(ws, row) end)
      add('-')
   elseif row and row.kind == 'dir' then
      add(ex(ws).expanded[row.rel] and 'Collapse' or 'Expand', function() M.activate(ws) end)
      add('Rename…', function() ops.rename_folder_prompt(ws, row.rel) end)
      add('-')
      add('Copy path', function() copy_path(row) end)
      add('Open with system app', function() open_system(ws, row) end)
      add('-')
   end
   add('New note here', function() M.new_note(ws) end)
   add('New folder here', function() M.new_folder(ws) end)
   add('-')
   add('Expand all', function() M.set_all(ws, true) end)
   add('Collapse all', function() M.set_all(ws, false) end)
   mouse.popup(items)
end

function M.set_keys(ws, buf)
   local function map(lhs, fn, desc)
      vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
   end
   local ops = require('tektite.ops')
   map('<CR>', function() M.activate(ws) end, 'Open note / toggle folder')
   map('o', function() M.activate(ws) end, 'Open note / toggle folder')
   map('<2-LeftMouse>', function()
      local row = row_at_cursor(ws)
      if row and row.kind == 'file' then
         M.activate(ws)
      end
   end, 'Open note')
   map('<LeftRelease>', function()
      -- Not after a click on the header, which changes the sort.
      local row = mouse.over_text() and row_at_cursor(ws)
      if row and row.kind == 'dir' then
         M.activate(ws)
      end
   end, 'Toggle folder')
   mouse.map(buf)
   mouse.register(buf, {
      right = function() M.context_menu(ws) end,
      middle = function()
         local row = row_at_cursor(ws)
         if row and row.kind == 'file' then
            M.activate(ws, 'vsplit')
         elseif row and row.kind == 'dir' then
            M.activate(ws)
         end
      end,
   })
   map('l', function() M.expand(ws) end, 'Expand folder / open note')
   map('h', function() M.collapse(ws) end, 'Collapse folder')
   map('<Space>', function()
      local row = row_at_cursor(ws)
      if row and row.kind == 'dir' then
         M.activate(ws)
      end
   end, 'Fold folder')
   map('H', function() M.set_all(ws, false) end, 'Collapse all')
   map('L', function() M.set_all(ws, true) end, 'Expand all')
   map('s', function() M.cycle_sort(ws) end, 'Cycle sort order')
   map('/', function() M.filter(ws) end, 'Filter by name')
   map('<Esc>', function() M.clear_filter(ws) end, 'Clear filter')
   map('<C-v>', function() M.activate(ws, 'vsplit') end, 'Open in vertical split')
   map('<C-x>', function() M.activate(ws, 'split') end, 'Open in split')
   map('<C-t>', function() M.activate(ws, 'tab') end, 'Open in tab page')
   map('a', function() M.new_note(ws) end, 'New note here')
   map('A', function() M.new_folder(ws) end, 'New folder here')
   map('r', function()
      local row = row_at_cursor(ws)
      if row and row.kind == 'file' then
         ops.rename_prompt(ws, row.rel)
      elseif row and row.kind == 'dir' then
         ops.rename_folder_prompt(ws, row.rel)
      end
   end, 'Rename')
   map('d', function()
      local row = row_at_cursor(ws)
      if row and row.kind == 'file' then
         ops.delete(ws, row.rel)
      end
   end, 'Delete (to trash)')
   map('y', function() copy_path(row_at_cursor(ws)) end, 'Copy path')
   map('Y', function() copy_link(ws, row_at_cursor(ws)) end, 'Copy wikilink')
   map('O', function() open_system(ws, row_at_cursor(ws)) end, 'Open with system app')
   map('R', function() require('tektite.actions').run('refresh') end, 'Reload vault')
   map('q', function() ws:close_explorer() end, 'Close explorer')
   map('<Tab>', function() ws:cycle_pane(1) end, 'Next pane')
   map('<S-Tab>', function() ws:cycle_pane(-1) end, 'Previous pane')
   map('?', function() require('tektite.help').show('explorer') end, 'Help')
   require('tektite.actions').map_scope(buf, 'global')
end

M.sorts = sorts
return M
