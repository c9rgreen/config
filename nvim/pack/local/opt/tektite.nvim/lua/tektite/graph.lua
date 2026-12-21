-- tektite.graph — the vault as a force-directed graph, drawn in a buffer
-- with braille dots for links and glyphs for notes. The layout animates
-- until it settles. The local graph shows one note and its neighbourhood.
--
-- Keys: hjkl pan · + - zoom · f fit · Tab/S-Tab step nodes · arrows pick
-- the nearest node that way · c centre on selection · L labels ·
-- u unresolved links · t tags · r rebuild layout · [ ] local depth ·
-- g global/local · <CR> open · q back to the note · ? help

local util = require('tektite.util')
local config = require('tektite.config')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.graph')
local uv = vim.uv
local counter = 0

local G = {}
G.__index = G

-- Braille dot bits for (x, y) inside a 2x4 cell.
local dot = {
   [0] = { [0] = 0x01, 0x02, 0x04, 0x40 },
   [1] = { [0] = 0x08, 0x10, 0x20, 0x80 },
}
local braille = {}
for i = 0, 255 do
   braille[i] = vim.fn.nr2char(0x2800 + i)
end

function G:build()
   local v = self.vault
   local d = v:derived()
   local old = self.by_id or {}
   local nodes, by_id, edges, seen = {}, {}, {}, {}

   local function add(id, label, kind, rel)
      if by_id[id] then
         return by_id[id]
      end
      local n = { id = id, label = label, kind = kind, rel = rel, deg = 0 }
      local o = old[id]
      if o then
         n.x, n.y = o.x, o.y
      end
      nodes[#nodes + 1] = n
      by_id[id] = n
      return n
   end
   local function edge(a, b)
      if a == b then
         return
      end
      local key = a.id < b.id and (a.id .. '\0' .. b.id) or (b.id .. '\0' .. a.id)
      if seen[key] then
         return
      end
      seen[key] = true
      edges[#edges + 1] = { a = a, b = b }
      a.deg, b.deg = a.deg + 1, b.deg + 1
   end

   local rels = {}
   for rel, f in pairs(v.files) do
      if f.ext == 'md' then
         rels[#rels + 1] = rel
      end
   end
   table.sort(rels)
   for _, rel in ipairs(rels) do
      add(rel, util.stem(rel), 'note', rel)
   end
   for _, from in ipairs(rels) do
      for _, o in ipairs(d.outgoing[from] or {}) do
         if o.to and by_id[o.to] then
            edge(by_id[from], by_id[o.to])
         elseif not o.to and o.target ~= '' and self.unresolved then
            edge(by_id[from], add('?' .. o.target:lower(), o.target, 'unresolved'))
         end
      end
   end
   if self.tags then
      local tags = vim.tbl_keys(d.tags)
      table.sort(tags)
      for _, tag in ipairs(tags) do
         local tn = add('#' .. tag, '#' .. tag, 'tag')
         for rel in pairs(d.tags[tag].notes) do
            if by_id[rel] then
               edge(by_id[rel], tn)
            end
         end
      end
   end

   -- Local graph: keep the nodes within `depth` links of the root.
   if self.root then
      local adj = {}
      for _, e in ipairs(edges) do
         adj[e.a] = adj[e.a] or {}
         adj[e.b] = adj[e.b] or {}
         table.insert(adj[e.a], e.b)
         table.insert(adj[e.b], e.a)
      end
      local start = by_id[self.root]
      local keep = {}
      if start then
         keep[start] = true
         local frontier = { start }
         for _ = 1, self.depth do
            local nxt = {}
            for _, n in ipairs(frontier) do
               for _, m in ipairs(adj[n] or {}) do
                  if not keep[m] then
                     keep[m] = true
                     nxt[#nxt + 1] = m
                  end
               end
            end
            frontier = nxt
         end
      end
      local kn, ke, kid = {}, {}, {}
      for _, n in ipairs(nodes) do
         if keep[n] then
            n.deg = 0
            kn[#kn + 1] = n
            kid[n.id] = n
         end
      end
      for _, e in ipairs(edges) do
         if keep[e.a] and keep[e.b] then
            ke[#ke + 1] = e
            e.a.deg, e.b.deg = e.a.deg + 1, e.b.deg + 1
         end
      end
      nodes, edges, by_id = kn, ke, kid
   end

   -- Seed new nodes on a spiral (deterministic, so layouts repeat).
   local placed = 0
   for i, n in ipairs(nodes) do
      if not n.x then
         local a = i * 2.39996
         local r = self.k * 0.6 * math.sqrt(i)
         n.x, n.y = math.cos(a) * r, math.sin(a) * r
      else
         placed = placed + 1
      end
      n.vx, n.vy = 0, 0
   end
   if self.root and by_id[self.root] then
      local r = by_id[self.root]
      r.x, r.y = 0, 0
   end
   self.nodes, self.edges, self.by_id = nodes, edges, by_id
   if self.sel_id and not by_id[self.sel_id] then
      self.sel_id = nil
   end
   self.temp = placed == #nodes and #nodes > 0 and self.k or self.k * 3
   self.steps = 0
end

-- One Fruchterman–Reingold iteration. Returns true while still moving.
function G:step()
   local nodes, k = self.nodes, self.k
   local n = #nodes
   if n == 0 then
      return false
   end
   local k2 = k * k
   for i = 1, n do
      nodes[i].dx, nodes[i].dy = 0, 0
   end
   for i = 1, n - 1 do
      local a = nodes[i]
      local ax, ay = a.x, a.y
      for j = i + 1, n do
         local b = nodes[j]
         local dx, dy = ax - b.x, ay - b.y
         local d2 = dx * dx + dy * dy
         if d2 < 0.01 then
            dx, dy, d2 = (i - j) * 0.1, 0.1, 0.02
         end
         local f = k2 / d2
         if d2 > 100 * k2 then
            f = f * 0.1 -- far apart: weak
         end
         a.dx, a.dy = a.dx + dx * f, a.dy + dy * f
         b.dx, b.dy = b.dx - dx * f, b.dy - dy * f
      end
   end
   for _, e in ipairs(self.edges) do
      local a, b = e.a, e.b
      local dx, dy = a.x - b.x, a.y - b.y
      local d = math.sqrt(dx * dx + dy * dy)
      local f = d / k
      a.dx, a.dy = a.dx - dx * f, a.dy - dy * f
      b.dx, b.dy = b.dx + dx * f, b.dy + dy * f
   end
   local temp = self.temp
   local fixed = self.root and self.by_id[self.root]
   for i = 1, n do
      local a = nodes[i]
      -- Gravity keeps unlinked notes from drifting away.
      a.dx = a.dx - a.x * 0.05
      a.dy = a.dy - a.y * 0.05
      local disp = math.sqrt(a.dx * a.dx + a.dy * a.dy)
      if disp > 0 and a ~= fixed then
         local lim = math.min(disp, temp)
         a.x = a.x + a.dx / disp * lim
         a.y = a.y + a.dy / disp * lim
      end
   end
   self.temp = temp * 0.96
   self.steps = self.steps + 1
   return self.temp > 0.05 * k and self.steps < 600
end

function G:fit()
   local nodes = self.nodes
   if #nodes == 0 or not self:win_ok() then
      self.cam = { x = 0, y = 0, zoom = 1 }
      return
   end
   local minx, maxx, miny, maxy = math.huge, -math.huge, math.huge, -math.huge
   for _, n in ipairs(nodes) do
      minx, maxx = math.min(minx, n.x), math.max(maxx, n.x)
      miny, maxy = math.min(miny, n.y), math.max(maxy, n.y)
   end
   local W, H = self:size()
   local sw, sh = W * 2, H * 4
   local bw, bh = math.max(maxx - minx, 1), math.max(maxy - miny, 1)
   -- Leave room for labels on the right.
   local zoom = math.min((sw - 24) / bw, (sh - 8) / bh)
   zoom = math.max(math.min(zoom, 4), 0.01)
   self.cam = { x = (minx + maxx) / 2 + 6 / zoom, y = (miny + maxy) / 2, zoom = zoom }
end

function G:win_ok()
   return self.win and vim.api.nvim_win_is_valid(self.win) and vim.api.nvim_win_get_buf(self.win) == self.buf
end

function G:size()
   return vim.api.nvim_win_get_width(self.win), vim.api.nvim_win_get_height(self.win)
end

function G:to_sub(x, y)
   local W, H = self:size()
   local c = self.cam
   return (x - c.x) * c.zoom + W, (y - c.y) * c.zoom + H * 2
end

-- Clip a segment to [0, w) x [0, h) (Liang–Barsky).
local function clip(x0, y0, x1, y1, w, h)
   local t0, t1 = 0, 1
   local dx, dy = x1 - x0, y1 - y0
   local p = { -dx, dx, -dy, dy }
   local q = { x0, w - 1 - x0, y0, h - 1 - y0 }
   for i = 1, 4 do
      if p[i] == 0 then
         if q[i] < 0 then
            return nil
         end
      else
         local t = q[i] / p[i]
         if p[i] < 0 then
            if t > t1 then
               return nil
            end
            if t > t0 then
               t0 = t
            end
         else
            if t < t0 then
               return nil
            end
            if t < t1 then
               t1 = t
            end
         end
      end
   end
   return x0 + t0 * dx, y0 + t0 * dy, x0 + t1 * dx, y0 + t1 * dy
end

function G:selected()
   return self.sel_id and self.by_id[self.sel_id]
end

function G:render()
   if not self:win_ok() then
      return
   end
   local W, H = self:size()
   if W < 4 or H < 2 then
      return
   end
   local SW, SH = W * 2, H * 4
   local bits, active = {}, {}
   local sel = self:selected()
   local near = {}
   if sel then
      near[sel] = true
   end

   for _, e in ipairs(self.edges) do
      local is_active = sel and (e.a == sel or e.b == sel)
      if is_active then
         near[e.a], near[e.b] = true, true
      end
      local ax, ay = self:to_sub(e.a.x, e.a.y)
      local bx, by = self:to_sub(e.b.x, e.b.y)
      local x0, y0, x1, y1 = clip(ax, ay, bx, by, SW, SH)
      if x0 then
         x0, y0, x1, y1 = math.floor(x0 + 0.5), math.floor(y0 + 0.5), math.floor(x1 + 0.5), math.floor(y1 + 0.5)
         local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
         local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
         local err = dx + dy
         local guard = 0
         while guard < SW + SH + 8 do
            guard = guard + 1
            if x0 >= 0 and x0 < SW and y0 >= 0 and y0 < SH then
               local cell = math.floor(y0 / 4) * W + math.floor(x0 / 2)
               bits[cell] = bit.bor(bits[cell] or 0, dot[x0 % 2][y0 % 4])
               if is_active then
                  active[cell] = true
               end
            end
            if x0 == x1 and y0 == y1 then
               break
            end
            local e2 = 2 * err
            if e2 >= dy then
               err = err + dy
               x0 = x0 + sx
            end
            if e2 <= dx then
               err = err + dx
               y0 = y0 + sy
            end
         end
      end
   end

   -- Cells: { ch, hl } with a node or label overriding the dots.
   local cells = {}
   for cell, b in pairs(bits) do
      cells[cell] = { braille[b], active[cell] and 'TektiteGraphEdgeActive' or 'TektiteGraphEdge' }
   end

   local current = self.current
   local order = {}
   for _, n in ipairs(self.nodes) do
      local sx, sy = self:to_sub(n.x, n.y)
      n.cx, n.cy = math.floor(sx / 2), math.floor(sy / 4)
      if n.cx >= 0 and n.cx < W and n.cy >= 0 and n.cy < H then
         order[#order + 1] = n
      end
   end
   -- Labels: the selection and its neighbours first, then by degree,
   -- skipping labels that would overlap one already placed.
   table.sort(order, function(a, b)
      local na, nb = near[a] and 1 or 0, near[b] and 1 or 0
      if na ~= nb then
         return na > nb
      end
      if a.deg ~= b.deg then
         return a.deg > b.deg
      end
      return a.label < b.label
   end)
   local taken = {}
   for _, n in ipairs(order) do
      taken[n.cy * W + n.cx] = true
   end
   if self.labels or sel then
      for _, n in ipairs(order) do
         if self.labels or near[n] then
            local text = util.truncate(n.label, 28)
            local w = util.width(text)
            local start = n.cx + 2
            if start + w > W then
               start = n.cx - 1 - w
            end
            local ok = start >= 0 and start + w <= W
            for c = start - 1, start + w do
               if ok and c >= 0 and c < W and taken[n.cy * W + c] and not (c == n.cx) then
                  ok = false
               end
            end
            if ok then
               local hl = (n == sel or near[n]) and 'TektiteGraphLabel' or (sel and 'TektiteGraphLabelDim' or 'TektiteGraphLabel')
               if n.kind == 'unresolved' then
                  hl = 'TektiteGraphLabelDim'
               end
               local c = start
               for ch in text:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
                  local cw = util.width(ch)
                  cells[n.cy * W + c] = { ch, hl }
                  taken[n.cy * W + c] = true
                  for extra = 1, cw - 1 do
                     cells[n.cy * W + c + extra] = { '', hl }
                     taken[n.cy * W + c + extra] = true
                  end
                  c = c + cw
               end
            end
         end
      end
   end
   for _, n in ipairs(order) do
      local glyph, hl
      if n.kind == 'unresolved' then
         glyph, hl = '○', 'TektiteGraphUnresolved'
      elseif n.kind == 'tag' then
         glyph, hl = '◆', 'TektiteGraphTag'
      else
         glyph = n.deg >= 6 and '●' or (n.deg >= 1 and '•' or '·')
         hl = n.rel == current and 'TektiteGraphCurrent' or 'TektiteGraphNode'
      end
      if n == sel then
         hl = 'TektiteGraphSelected'
         glyph = n.kind == 'unresolved' and '○' or '●'
      end
      cells[n.cy * W + n.cx] = { glyph, hl }
   end

   -- Lines and highlights.
   local lines, marks = {}, {}
   local sel_pos
   for row = 0, H - 1 do
      local parts, byte = {}, 0
      local run_hl, run_start
      for col = 0, W - 1 do
         local cell = cells[row * W + col]
         local ch, hl = ' ', nil
         if cell then
            ch, hl = cell[1], cell[2]
         end
         if hl ~= run_hl then
            if run_hl then
               marks[#marks + 1] = { row, run_start, byte, run_hl }
            end
            run_hl, run_start = hl, byte
         end
         if sel and sel.cx == col and sel.cy == row then
            sel_pos = { row + 1, byte }
         end
         parts[#parts + 1] = ch
         byte = byte + #ch
      end
      if run_hl then
         marks[#marks + 1] = { row, run_start, byte, run_hl }
      end
      lines[row + 1] = table.concat(parts)
   end

   local buf = self.buf
   vim.bo[buf].modifiable = true
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   for _, m in ipairs(marks) do
      vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
   end
   pcall(vim.api.nvim_win_set_cursor, self.win, sel_pos or { 1, 0 })
   vim.fn.winrestview({ topline = 1, leftcol = 0 })

   local on = function(b) return b and 'on' or 'off' end
   local title = self.root and ('Local graph: ' .. util.stem(self.root) .. ' (depth ' .. self.depth .. ')') or 'Graph'
   local counts = string.format('%d nodes · %d links', #self.nodes, #self.edges)
   if sel then
      counts = counts .. ' · ' .. sel.label .. ' (' .. sel.deg .. ')'
   end
   local status = ' ' .. title .. ' · ' .. counts
   local flags = string.format('L labels %s  u unresolved %s  t tags %s  ? help ', on(self.labels), on(self.unresolved), on(self.tags))
   local bar = require('tektite.bar')
   if bar.enabled() then
      vim.wo[self.win].winbar = bar.head(title:gsub('%%', '%%%%'), counts:gsub('%%', '%%%%'))
         .. '%<%=%#TektiteBarDim#' .. flags
      return
   end
   vim.wo[self.win].winbar = '%#TektitePanelTitle#' .. status:gsub('%%', '%%%%') .. '%=%#TektiteHint#' .. flags
end

function G:animate()
   if self.timer then
      return
   end
   self.timer = uv.new_timer()
   self.timer:start(0, 30, vim.schedule_wrap(function()
      if not self:win_ok() or not self.timer then
         self:stop()
         return
      end
      local start = uv.hrtime()
      local moving = true
      local budget = (config.options.graph.budget or 12) * 1e6
      repeat
         moving = self:step()
      until not moving or uv.hrtime() - start > budget
      if self.auto_fit then
         self:fit()
      end
      self:render()
      if not moving then
         self:stop()
      end
   end))
end

function G:stop()
   if self.timer then
      self.timer:stop()
      self.timer:close()
      self.timer = nil
   end
end

function G:rebuild(scramble)
   if scramble then
      self.by_id = {}
   end
   self:build()
   self.auto_fit = true
   self:fit()
   self:render()
   self:animate()
end

function G:pan(dx, dy)
   local W, H = self:size()
   self.auto_fit = false
   self.cam.x = self.cam.x + dx * (W * 2) * 0.15 / self.cam.zoom
   self.cam.y = self.cam.y + dy * (H * 4) * 0.15 / self.cam.zoom
   self:render()
end

function G:zoom_by(f)
   self.auto_fit = false
   self.cam.zoom = math.max(0.005, math.min(self.cam.zoom * f, 20))
   self:render()
end

function G:center()
   local s = self:selected()
   if s then
      self.auto_fit = false
      self.cam.x, self.cam.y = s.x, s.y
      self:render()
   end
end

function G:step_sel(delta)
   if #self.nodes == 0 then
      return
   end
   local list = vim.deepcopy(self.nodes)
   table.sort(list, function(a, b) return a.label:lower() < b.label:lower() end)
   local idx = 0
   for i, n in ipairs(list) do
      if n.id == self.sel_id then
         idx = i
      end
   end
   local n = list[(idx - 1 + delta) % #list + 1]
   self.sel_id = n.id
   self:ensure_visible(self.by_id[n.id])
   self:render()
end

function G:ensure_visible(n)
   local W, H = self:size()
   local sx, sy = self:to_sub(n.x, n.y)
   if sx < 0 or sx >= W * 2 or sy < 0 or sy >= H * 4 then
      self.auto_fit = false
      self.cam.x, self.cam.y = n.x, n.y
   end
end

-- Select the nearest node in a direction (dx, dy of -1/0/1).
function G:select_dir(dx, dy)
   local s = self:selected()
   if not s then
      self:step_sel(1)
      return
   end
   local best, best_score
   for _, n in ipairs(self.nodes) do
      if n ~= s then
         local vx, vy = n.x - s.x, n.y - s.y
         local along = vx * dx + vy * dy
         if along > 0 then
            local perp = math.abs(vx * dy - vy * dx)
            local score = along + perp * 2.5
            if not best_score or score < best_score then
               best, best_score = n, score
            end
         end
      end
   end
   if best then
      self.sel_id = best.id
      self:ensure_visible(best)
      self:render()
   end
end

-- Select the node nearest a screen cell. Returns it.
function G:select_at(col, row)
   local best, bd
   for _, n in ipairs(self.nodes) do
      if n.cx then
         local d = (n.cx - col) ^ 2 + ((n.cy - row) * 2) ^ 2
         if not bd or d < bd then
            best, bd = n, d
         end
      end
   end
   if best and bd <= 36 then
      self.sel_id = best.id
      self:render()
      return best
   end
end

function G:open_selected()
   local s = self:selected()
   if not s then
      return
   end
   local ws = self.ws
   if s.kind == 'note' then
      ws:open_note(s.rel)
   elseif s.kind == 'unresolved' then
      require('tektite.note').open_target(ws, s.label, nil, nil, nil)
   elseif s.kind == 'tag' then
      require('tektite.actions').search_tag(s.label:sub(2))
   end
end

-- The right-click menu for the node under the mouse, or for the graph.
function G:context_menu(pos)
   local n = self:select_at(pos.wincol - 1, pos.line - 1)
   local items = {}
   if n then
      items[#items + 1] = { 'Open', function() self:open_selected() end }
      if n.kind == 'note' then
         items[#items + 1] = { 'Local graph of this note', function()
            self.root = n.rel
            self:rebuild()
         end }
      end
      items[#items + 1] = { 'Centre on this node', function() self:center() end }
      items[#items + 1] = '-'
   end
   if self.root then
      items[#items + 1] = { 'Global graph', function()
         self.root = nil
         self:rebuild()
      end }
   end
   items[#items + 1] = { 'Fit to window', function()
      self.auto_fit = true
      self:fit()
      self:render()
   end }
   items[#items + 1] = { (self.labels and 'Hide' or 'Show') .. ' labels', function()
      self.labels = not self.labels
      self:render()
   end }
   items[#items + 1] = { (self.unresolved and 'Hide' or 'Show') .. ' unresolved links', function()
      self.unresolved = not self.unresolved
      self:rebuild()
   end }
   items[#items + 1] = { (self.tags and 'Hide' or 'Show') .. ' tags', function()
      self.tags = not self.tags
      self:rebuild()
   end }
   require('tektite.mouse').popup(items)
end

function G:close()
   self:stop()
   if self:win_ok() then
      local prev = self.prev_buf
      if prev and vim.api.nvim_buf_is_valid(prev) then
         vim.api.nvim_win_set_buf(self.win, prev)
      else
         local note = self.ws:initial_note()
         if note then
            self.ws:open_note(note)
         else
            vim.api.nvim_win_set_buf(self.win, vim.api.nvim_create_buf(true, false))
         end
      end
   end
end

local window_opts = { 'number', 'relativenumber', 'signcolumn', 'foldcolumn', 'statuscolumn', 'wrap', 'list', 'cursorline', 'cursorcolumn', 'spell', 'colorcolumn', 'winbar', 'conceallevel' }

function G:setup_window()
   local wo = vim.wo[self.win]
   self.saved = {}
   for _, o in ipairs(window_opts) do
      self.saved[o] = wo[o]
   end
   wo.number = false
   wo.relativenumber = false
   wo.signcolumn = 'no'
   wo.foldcolumn = '0'
   wo.statuscolumn = ''
   wo.wrap = false
   wo.list = false
   wo.cursorline = false
   wo.cursorcolumn = false
   wo.spell = false
   wo.colorcolumn = ''
   wo.conceallevel = 0
end

function G:restore_window()
   if self.saved and self.win and vim.api.nvim_win_is_valid(self.win) then
      for o, val in pairs(self.saved) do
         pcall(function() vim.wo[self.win][o] = val end)
      end
   end
   self.saved = nil
end

function G:set_keys()
   local buf = self.buf
   local function map(lhs, fn, desc)
      vim.keymap.set('n', lhs, fn, { buffer = buf, nowait = true, desc = desc })
   end
   map('h', function() self:pan(-1, 0) end, 'Pan left')
   map('l', function() self:pan(1, 0) end, 'Pan right')
   map('k', function() self:pan(0, -1) end, 'Pan up')
   map('j', function() self:pan(0, 1) end, 'Pan down')
   map('+', function() self:zoom_by(1.25) end, 'Zoom in')
   map('=', function() self:zoom_by(1.25) end, 'Zoom in')
   map('-', function() self:zoom_by(0.8) end, 'Zoom out')
   map('<ScrollWheelUp>', function() self:zoom_by(1.15) end, 'Zoom in')
   map('<ScrollWheelDown>', function() self:zoom_by(1 / 1.15) end, 'Zoom out')
   map('<ScrollWheelLeft>', function() self:pan(-0.2, 0) end, 'Pan left')
   map('<ScrollWheelRight>', function() self:pan(0.2, 0) end, 'Pan right')
   map('f', function()
      self.auto_fit = true
      self:fit()
      self:render()
   end, 'Fit to window')
   map('<Tab>', function() self:step_sel(1) end, 'Next node')
   map('<S-Tab>', function() self:step_sel(-1) end, 'Previous node')
   map('<Left>', function() self:select_dir(-1, 0) end, 'Select node to the left')
   map('<Right>', function() self:select_dir(1, 0) end, 'Select node to the right')
   map('<Up>', function() self:select_dir(0, -1) end, 'Select node above')
   map('<Down>', function() self:select_dir(0, 1) end, 'Select node below')
   map('c', function() self:center() end, 'Centre on selection')
   map('L', function()
      self.labels = not self.labels
      self:render()
   end, 'Toggle labels')
   map('u', function()
      self.unresolved = not self.unresolved
      self:rebuild()
   end, 'Toggle unresolved links')
   map('t', function()
      self.tags = not self.tags
      self:rebuild()
   end, 'Toggle tags')
   map('r', function() self:rebuild(true) end, 'Rebuild layout')
   map(']', function()
      if self.root then
         self.depth = self.depth + 1
         self:rebuild()
      end
   end, 'Local graph: one more level')
   map('[', function()
      if self.root and self.depth > 1 then
         self.depth = self.depth - 1
         self:rebuild()
      end
   end, 'Local graph: one level less')
   map('g', function()
      if self.root then
         self.root = nil
      else
         local s = self:selected()
         self.root = s and s.kind == 'note' and s.rel or self.current
      end
      self:rebuild()
   end, 'Switch global / local graph')
   map('<CR>', function() self:open_selected() end, 'Open selected')
   map('o', function() self:open_selected() end, 'Open selected')
   local mouse = require('tektite.mouse')
   -- A click outside the graph's text (another window, the tabs) does what
   -- it would anywhere else.
   local function in_graph()
      local pos = mouse.over_text()
      return pos and pos.winid == self.win and pos or nil
   end
   local function pass(key)
      vim.api.nvim_feedkeys(vim.keycode(key), 'n', false)
   end
   map('<LeftMouse>', function()
      local pos = in_graph()
      if not pos then
         return pass('<LeftMouse>')
      end
      self:select_at(pos.wincol - 1, pos.line - 1)
      self.drag = mouse.enabled() and { col = pos.screencol, row = pos.screenrow } or nil
   end, 'Select node')
   -- Dragging pans: the graph follows the mouse.
   map('<LeftDrag>', function()
      if not self.drag then
         return pass('<LeftDrag>')
      end
      local pos = vim.fn.getmousepos()
      local dx, dy = pos.screencol - self.drag.col, pos.screenrow - self.drag.row
      if dx ~= 0 or dy ~= 0 then
         self.drag = { col = pos.screencol, row = pos.screenrow }
         self.auto_fit = false
         self.cam.x = self.cam.x - dx * 2 / self.cam.zoom
         self.cam.y = self.cam.y - dy * 4 / self.cam.zoom
         self:render()
      end
   end, 'Pan')
   map('<LeftRelease>', function()
      if not self.drag then
         return pass('<LeftRelease>')
      end
      self.drag = nil
   end, 'End pan')
   map('<2-LeftMouse>', function()
      local pos = in_graph()
      if not pos then
         return pass('<2-LeftMouse>')
      end
      if self:select_at(pos.wincol - 1, pos.line - 1) then
         self:open_selected()
      end
   end, 'Open node')
   mouse.map(buf)
   mouse.register(buf, {
      right = function(pos) self:context_menu(pos) end,
   })
   map('q', function() self:close() end, 'Back to the note')
   map('<Esc>', function() self:close() end, 'Back to the note')
   map('?', function() require('tektite.help').show('graph') end, 'Help')
   require('tektite.actions').map_scope(buf, 'global')
end

-- Open the graph in the workspace's note window. `root` (a rel) makes it
-- the local graph of that note.
function M.open(ws, root)
   local win = ws:main_win()
   local prev = vim.api.nvim_win_get_buf(win)
   local current = ws.vault:rel(vim.api.nvim_buf_get_name(prev))
   -- Opening from an existing graph replaces it.
   local existing = vim.b[prev].tektite_graph
   if existing then
      prev = existing.prev_buf
   end
   counter = counter + 1
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_name(buf, 'tektite://' .. ws.vault.name .. '/graph/' .. counter)
   vim.bo[buf].buftype = 'nofile'
   vim.bo[buf].bufhidden = 'wipe'
   vim.bo[buf].swapfile = false
   vim.bo[buf].filetype = 'tektitegraph'
   local gopts = config.options.graph
   local self = setmetatable({
      ws = ws,
      vault = ws.vault,
      buf = buf,
      win = win,
      prev_buf = prev,
      current = current,
      root = root,
      depth = gopts.local_depth or 1,
      labels = gopts.labels,
      unresolved = gopts.unresolved,
      tags = gopts.tags,
      k = 12,
      sel_id = root or current,
      auto_fit = true,
      cam = { x = 0, y = 0, zoom = 1 },
   }, G)
   vim.b[buf].tektite_graph = { prev_buf = prev }
   vim.api.nvim_win_set_buf(win, buf)
   vim.api.nvim_set_current_win(win)
   self:setup_window()
   self:set_keys()

   local group = vim.api.nvim_create_augroup('tektite.graph.' .. buf, { clear = true })
   vim.api.nvim_create_autocmd('BufWinLeave', {
      group = group,
      buffer = buf,
      callback = function()
         self:stop()
         self:restore_window()
      end,
   })
   vim.api.nvim_create_autocmd('BufWipeout', {
      group = group,
      buffer = buf,
      callback = function()
         self:stop()
         pcall(vim.api.nvim_del_augroup_by_id, group)
      end,
   })
   vim.api.nvim_create_autocmd({ 'WinResized', 'VimResized' }, {
      group = group,
      callback = function()
         if self:win_ok() then
            if self.auto_fit then
               self:fit()
            end
            self:render()
         end
      end,
   })
   vim.api.nvim_create_autocmd('User', {
      group = group,
      pattern = 'TektiteIndexChanged',
      callback = function(ev)
         if self:win_ok() and (ev.data or {}).root == self.vault.root then
            self:build()
            self:render()
            self:animate()
         end
      end,
   })
   self:rebuild()
   return self
end

return M
