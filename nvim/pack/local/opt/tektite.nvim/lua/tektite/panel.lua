-- tektite.panel — the right sidebar. It cycles through views of the note
-- in the main window: Outline (headings), Backlinks (notes linking here,
-- each with its line of context), Tags (every tag in the vault, expandable
-- to the notes using it) and Links (outgoing links, unresolved dimmed).

local util = require('tektite.util')
local config = require('tektite.config')
local state = require('tektite.state')
local parse = require('tektite.parse')
local icons = require('tektite.icons')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.panel')
local ns_cur = vim.api.nvim_create_namespace('tektite.panel.current')

local titles = { outline = 'Outline', backlinks = 'Backlinks', tags = 'Tags', links = 'Links' }

local function pn(ws)
   if not ws.pn then
      ws.pn = { rows = {}, open_tags = {} }
   end
   return ws.pn
end

function M.buffer(ws)
   local p = pn(ws)
   if p.buf and vim.api.nvim_buf_is_valid(p.buf) then
      return p.buf
   end
   local buf = vim.api.nvim_create_buf(false, true)
   p.buf = buf
   vim.api.nvim_buf_set_name(buf, 'tektite://' .. ws.vault.name .. '/panel/' .. ws.tab)
   vim.bo[buf].buftype = 'nofile'
   vim.bo[buf].bufhidden = 'hide'
   vim.bo[buf].swapfile = false
   vim.bo[buf].modifiable = false
   vim.bo[buf].filetype = 'tektitepanel'
   M.set_keys(ws, buf)

   vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
      group = vim.api.nvim_create_augroup('tektite.panel.' .. buf, { clear = true }),
      callback = function(ev)
         if ws.panel_view == 'outline' and ws:valid(ws.panel) and vim.api.nvim_get_current_win() == ws.main then
            M.mark_section(ws, ev.buf)
         end
      end,
   })
   vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
      group = vim.api.nvim_create_augroup('tektite.panel.text.' .. buf, { clear = true }),
      callback = util.debounce(200, function()
         if ws.panel_view == 'outline' and ws:valid(ws.panel) then
            M.render(ws)
         end
      end),
   })
   return buf
end

function M.winbar()
   local win = vim.g.statusline_winid
   local ws = require('tektite.workspace').for_win(win)
   if not ws then
      return ''
   end
   local bar = require('tektite.bar')
   local out, items = {}, {}
   for i, view in ipairs(config.options.panel.views) do
      local hl = view == ws.panel_view and '%#TektitePanelTabActive#' or '%#TektitePanelTab#'
      out[#out + 1] = string.format('%s%%%d@v:lua.TektitePanelClick@ %s %%X', hl, i, titles[view] or view)
      items[#items + 1] = {
         text = titles[view] or view, active = view == ws.panel_view,
         click = ('%%%d@v:lua.TektitePanelClick@'):format(i),
      }
   end
   if bar.enabled() then
      return bar.tabs(items)
   end
   return table.concat(out, '%#TektitePanelTab#│')
end

function _G.TektitePanelClick(idx)
   local ws = require('tektite.workspace').current()
   if ws then
      M.show(ws, config.options.panel.views[idx])
   end
end

-- Lines of the note: from its buffer when loaded (so unsaved headings
-- show), else from the index.
local function note_lines(ws, rel)
   for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and ws.vault:rel(vim.api.nvim_buf_get_name(buf)) == rel then
         return vim.api.nvim_buf_get_lines(buf, 0, -1, false), buf
      end
   end
   local text = util.read(ws.vault:path(rel))
   return text and parse.split_lines(text) or {}
end

-- `lead` followed by the file's icon (when icons are on). Returns the text
-- and the highlights for the icon.
local function with_icon(lead, path, hl_override)
   local icon, hl = icons.file(path)
   if not icon then
      return lead, {}
   end
   return lead .. icon .. ' ', { { #lead, #lead + #icon, hl_override or hl } }
end

local renderers = {}

function renderers.outline(ws, rel, add)
   local lines = note_lines(ws, rel)
   local res = parse.parse(lines)
   if #res.headings == 0 then
      add('  No headings', nil, { { 0, -1, 'Comment' } })
      return
   end
   local min = 6
   for _, h in ipairs(res.headings) do
      min = math.min(min, h.level)
   end
   for _, h in ipairs(res.headings) do
      local indent = string.rep('  ', h.level - min)
      local text = ' ' .. indent .. (h.text ~= '' and h.text or '(untitled)')
      add(text, { kind = 'heading', rel = rel, lnum = h.lnum }, { { 1 + #indent, -1, 'TektiteH' .. h.level } })
   end
end

function renderers.backlinks(ws, rel, add)
   local links = ws.vault:backlinks(rel)
   if #links == 0 then
      add('  No backlinks', nil, { { 0, -1, 'Comment' } })
      return
   end
   local by_note, order = {}, {}
   for _, l in ipairs(links) do
      if not by_note[l.from] then
         by_note[l.from] = {}
         order[#order + 1] = l.from
      end
      table.insert(by_note[l.from], l)
   end
   table.sort(order, function(a, b) return util.stem(a):lower() < util.stem(b):lower() end)
   local count = #links
   add(string.format(' %d linked mention%s', count, count == 1 and '' or 's'), nil, { { 0, -1, 'TektiteCount' } })
   for _, from in ipairs(order) do
      local name = util.stem(from)
      local list = by_note[from]
      local lead, hls = with_icon(' ', from)
      local text = lead .. name .. ' (' .. #list .. ')'
      hls[#hls + 1] = { #lead, #lead + #name, 'TektiteLink' }
      hls[#hls + 1] = { #lead + #name, -1, 'TektiteCount' }
      add(text, { kind = 'note', rel = from, lnum = list[1].lnum }, hls)
      local lines = note_lines(ws, from)
      local seen = {}
      for _, l in ipairs(list) do
         if not seen[l.lnum] then
            seen[l.lnum] = true
            local ctx = vim.trim(lines[l.lnum] or '')
            add('   ' .. ctx, { kind = 'note', rel = from, lnum = l.lnum }, { { 3, -1, 'TektiteContext' } })
         end
      end
   end
end

function renderers.links(ws, rel, add)
   local out = ws.vault:derived().outgoing[rel] or {}
   if #out == 0 then
      add('  No outgoing links', nil, { { 0, -1, 'Comment' } })
      return
   end
   local seen = {}
   for _, l in ipairs(out) do
      local key = (l.to or ('?' .. l.target:lower())) .. '#' .. (l.link.heading or '')
      if l.target ~= '' and not seen[key] then
         seen[key] = true
         local label = l.to and util.stem(l.to) or l.target
         if l.link.heading then
            label = label .. ' › ' .. l.link.heading
         end
         local group = l.to and 'TektiteLink' or 'TektiteLinkUnresolved'
         local path = l.to or (l.target:match('%.[%w]+$') and l.target or (l.target .. '.md'))
         local lead, hls = with_icon(' ' .. (l.link.embed and '↳ ' or ''), path, not l.to and group or nil)
         hls[#hls + 1] = { #lead, -1, group }
         add(lead .. label, {
            kind = l.to and 'note' or 'unresolved',
            rel = l.to,
            target = l.target,
            heading = l.link.heading,
         }, hls)
      end
   end
end

function renderers.tags(ws, rel, add)
   local p = pn(ws)
   local tags = ws.vault:derived().tags
   local names = vim.tbl_keys(tags)
   table.sort(names, function(a, b) return a:lower() < b:lower() end)
   if #names == 0 then
      add('  No tags', nil, { { 0, -1, 'Comment' } })
      return
   end
   local mine = {}
   local note = rel and ws.vault:note(rel)
   for _, t in ipairs(note and note.tags or {}) do
      mine[t.tag] = true
   end
   for _, name in ipairs(names) do
      local t = tags[name]
      local open = p.open_tags[name]
      local marker = open and '▾ ' or '▸ '
      local text = ' ' .. marker .. '#' .. name
      local count = ' ' .. t.count
      add(text .. count, { kind = 'tag', tag = name }, {
         { 1, 1 + #marker, 'TektiteMarker' },
         { 1 + #marker, #text, mine[name] and 'TektiteCurrent' or 'TektiteTag' },
         { #text, -1, 'TektiteCount' },
      })
      if open then
         local rels = vim.tbl_keys(t.notes)
         table.sort(rels, function(a, b) return util.stem(a):lower() < util.stem(b):lower() end)
         for _, r in ipairs(rels) do
            local first
            for _, nt in ipairs((ws.vault:note(r) or {}).tags or {}) do
               if nt.tag == name then
                  first = nt.lnum
                  break
               end
            end
            local lead, hls = with_icon('     ', r)
            hls[#hls + 1] = { #lead, -1, 'TektiteLink' }
            add(lead .. util.stem(r), { kind = 'note', rel = r, lnum = first }, hls)
         end
      end
   end
end

function M.render(ws)
   local p = pn(ws)
   if not p.buf or not vim.api.nvim_buf_is_valid(p.buf) then
      return
   end
   local rel = ws:current_rel()
   if rel and not ws.vault.files[rel] then
      rel = nil
   end
   if rel then
      p.rel = rel
   else
      rel = p.rel and ws.vault.files[p.rel] and p.rel or nil
   end
   local lines, marks, rows = {}, {}, {}
   local function add(text, row, hls)
      lines[#lines + 1] = text
      rows[#lines] = row
      for _, h in ipairs(hls or {}) do
         marks[#marks + 1] = { #lines - 1, h[1], h[2], h[3] }
      end
   end
   local view = ws.panel_view
   if not renderers[view] then
      view = 'outline'
      ws.panel_view = view
   end
   if not rel and view ~= 'tags' then
      add('  No note open', nil, { { 0, -1, 'Comment' } })
   else
      renderers[view](ws, rel, add)
   end
   p.rows = rows
   local buf = p.buf
   vim.bo[buf].modifiable = true
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   for _, m in ipairs(marks) do
      local len = #lines[m[1] + 1]
      local s = math.min(m[2], len)
      local e = m[3] == -1 and len or math.min(m[3], len)
      if e > s then
         vim.api.nvim_buf_set_extmark(buf, ns, m[1], s, { end_col = e, hl_group = m[4] })
      end
   end
   if view == 'outline' then
      local _, nbuf = ws:current_rel()
      M.mark_section(ws, nbuf)
   end
end

-- Highlight the heading of the section the cursor is in.
function M.mark_section(ws, buf)
   local p = pn(ws)
   if not p.buf or not vim.api.nvim_buf_is_valid(p.buf) then
      return
   end
   vim.api.nvim_buf_clear_namespace(p.buf, ns_cur, 0, -1)
   if not ws:valid(ws.main) or vim.api.nvim_win_get_buf(ws.main) ~= buf then
      return
   end
   local cursor = vim.api.nvim_win_get_cursor(ws.main)[1]
   local best
   for lnum, row in pairs(p.rows) do
      if row and row.kind == 'heading' and row.lnum <= cursor and (not best or row.lnum > p.rows[best].lnum) then
         best = lnum
      end
   end
   if best then
      vim.api.nvim_buf_set_extmark(p.buf, ns_cur, best - 1, 0, { line_hl_group = 'CursorLine', sign_text = '▌', sign_hl_group = 'TektiteCurrent' })
      if ws:valid(ws.panel) and vim.api.nvim_get_current_win() ~= ws.panel then
         pcall(vim.api.nvim_win_set_cursor, ws.panel, { best, 0 })
      end
   end
end

function M.show(ws, view)
   ws.panel_view = view
   state.set(ws.vault.root, 'panel_view', view)
   if not ws:valid(ws.panel) then
      local cur = vim.api.nvim_get_current_win()
      ws:open_panel(false)
      vim.api.nvim_set_current_win(cur)
   end
   M.render(ws)
   vim.cmd('redrawstatus!')
end

function M.cycle(ws, delta)
   local views = config.options.panel.views
   local idx = 1
   for i, v in ipairs(views) do
      if v == ws.panel_view then
         idx = i
      end
   end
   M.show(ws, views[(idx - 1 + (delta or 1)) % #views + 1])
end

function M.activate(ws, how)
   local p = pn(ws)
   local lnum = vim.api.nvim_win_get_cursor(0)[1]
   local row = p.rows[lnum]
   if not row then
      return
   end
   if row.kind == 'tag' then
      p.open_tags[row.tag] = not p.open_tags[row.tag] or nil
      M.render(ws)
      pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
   elseif row.kind == 'heading' then
      local win = ws:main_win()
      vim.api.nvim_set_current_win(win)
      local _, buf = ws:current_rel()
      if ws.vault:rel(vim.api.nvim_buf_get_name(buf)) ~= row.rel then
         ws:open_note(row.rel)
      end
      pcall(vim.api.nvim_win_set_cursor, 0, { row.lnum, 0 })
      vim.cmd('normal! zvzt')
   elseif row.kind == 'note' then
      ws:open_note(row.rel, { lnum = row.lnum, heading = row.heading, how = how })
   elseif row.kind == 'unresolved' then
      require('tektite.note').open_target(ws, row.target, row.heading, nil, p.rel)
   end
end

-- The right-click menu for the row under the cursor.
function M.context_menu(ws)
   local p = pn(ws)
   local row = p.rows[vim.api.nvim_win_get_cursor(0)[1]]
   if not row then
      return
   end
   local mouse = require('tektite.mouse')
   local items = {}
   if row.kind == 'heading' then
      items[#items + 1] = { 'Jump to heading', function() M.activate(ws) end }
   elseif row.kind == 'tag' then
      items[#items + 1] = { p.open_tags[row.tag] and 'Collapse' or 'Expand', function() M.activate(ws) end }
      items[#items + 1] = { 'Search #' .. row.tag, function() require('tektite.actions').search_tag(row.tag) end }
   elseif row.kind == 'note' then
      items[#items + 1] = { 'Open', function() M.activate(ws) end }
      items[#items + 1] = { 'Open in vertical split', function() M.activate(ws, 'vsplit') end }
      items[#items + 1] = { 'Open in split', function() M.activate(ws, 'split') end }
      items[#items + 1] = '-'
      items[#items + 1] = { 'Copy wikilink', function() mouse.copy('[[' .. ws.vault:link_text(row.rel) .. ']]') end }
   else
      items[#items + 1] = { 'Open', function() M.activate(ws) end }
   end
   mouse.popup(items)
end

function M.set_keys(ws, buf)
   local function map(lhs, fn, desc)
      vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
   end
   map('<CR>', function() M.activate(ws) end, 'Jump / open / expand tag')
   map('o', function() M.activate(ws) end, 'Jump / open / expand tag')
   local mouse = require('tektite.mouse')
   map('<2-LeftMouse>', function()
      local row = pn(ws).rows[vim.api.nvim_win_get_cursor(0)[1]]
      -- With the mouse on, the first click already toggled a tag.
      if not (row and row.kind == 'tag' and mouse.enabled()) then
         M.activate(ws)
      end
   end, 'Jump / open')
   if mouse.enabled() then
      -- One click opens or closes a tag, as it does a folder in the explorer.
      map('<LeftRelease>', function()
         local pos = mouse.over_text()
         local row = pos and pos.winid == vim.api.nvim_get_current_win() and pn(ws).rows[pos.line]
         if row and row.kind == 'tag' then
            M.activate(ws)
         end
      end, 'Open / close tag')
   end
   mouse.map(buf)
   mouse.register(buf, {
      right = function() M.context_menu(ws) end,
      middle = function()
         local row = pn(ws).rows[vim.api.nvim_win_get_cursor(0)[1]]
         M.activate(ws, row and row.kind == 'note' and 'vsplit' or nil)
      end,
   })
   map('<C-v>', function() M.activate(ws, 'vsplit') end, 'Open in vertical split')
   map('<C-x>', function() M.activate(ws, 'split') end, 'Open in split')
   map('>', function() M.cycle(ws, 1) end, 'Next view')
   map('<', function() M.cycle(ws, -1) end, 'Previous view')
   for i, view in ipairs(config.options.panel.views) do
      map(tostring(i), function() M.show(ws, view) end, 'Show ' .. (titles[view] or view))
   end
   map('q', function() ws:close_panel() end, 'Close panel')
   map('<Tab>', function() ws:cycle_pane(1) end, 'Next pane')
   map('<S-Tab>', function() ws:cycle_pane(-1) end, 'Previous pane')
   map('?', function() require('tektite.help').show('panel') end, 'Help')
   require('tektite.actions').map_scope(buf, 'global')
end

return M
