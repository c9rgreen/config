-- tektite.picker — the quick switcher, vault search, find in note, tag
-- search, link insertion, command palette and vault list.
--
-- Pickers open in mini.pick when it is set up (config.picker), else in
-- tektite's own two floats: a prompt line and a result list. Fuzzy
-- matching comes from mini.fuzzy when mini.nvim is installed, else from
-- matchfuzzypos().
--
-- picker.open({
--    title = 'Quick switcher',
--    items = { { text = '...', ... } } | function(query, done),
--    fuzzy = true,           -- fuzzy-filter static items (else substring)
--    on_select = function(item, query, how) end,  -- how: edit|split|vsplit|tab
--    on_create = function(query) end,              -- offers "Create ..." row
--    create_label = 'Create note',
--    keys = { ['<C-f>'] = function(query) end },   -- extra prompt keys
--    query = 'initial text',
-- })
--
-- Item fields: text (shown and matched), hl ({ {s, e, group} } byte
-- ranges into text, 0-based end-exclusive), icon ({ glyph, group }, drawn
-- before text and not matched), path/lnum or bufnr/lnum (for mini.pick's
-- preview), and anything the caller needs.

local util = require('tektite.util')
local config = require('tektite.config')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.picker')

local function smartcase_find(text, query)
   if query:find('%u') then
      return text:find(query, 1, true)
   end
   return text:lower():find(query:lower(), 1, true)
end

-- Fuzzy-match `query` against `texts`, best first: a list of
-- { idx, ranges }, where ranges are the matched { start, end } bytes
-- (0-based, end-exclusive).
local function fuzzy_match(texts, query)
   local out = {}
   local ok, fuzzy = pcall(require, 'mini.fuzzy')
   if ok then
      local _, idx = fuzzy.filtersort(query, texts)
      for n, i in ipairs(idx) do
         -- Positions are 1-based bytes; join neighbors into ranges.
         local ranges = {}
         for _, pos in ipairs(fuzzy.match(query, texts[i]).positions or {}) do
            local last = ranges[#ranges]
            if last and last[2] == pos - 1 then
               last[2] = pos
            else
               ranges[#ranges + 1] = { pos - 1, pos }
            end
         end
         out[n] = { idx = i, ranges = ranges }
      end
      return out
   end
   local keyed = {}
   for i, text in ipairs(texts) do
      keyed[i] = { text = text, idx = i }
   end
   local res = vim.fn.matchfuzzypos(keyed, query, { key = 'text', limit = 1000 })
   for n, m in ipairs(res[1]) do
      local ranges = {}
      for _, char in ipairs(res[2][n]) do
         ranges[#ranges + 1] = {
            vim.str_byteindex(m.text, 'utf-32', char, false),
            vim.str_byteindex(m.text, 'utf-32', char + 1, false),
         }
      end
      out[n] = { idx = m.idx, ranges = ranges }
   end
   return out
end

-- Filter items by query; returns a list of { item, idx, ranges }.
local function filter(items, query, fuzzy)
   local out = {}
   if query == '' then
      for i, it in ipairs(items) do
         out[i] = { item = it, idx = i }
      end
   elseif fuzzy then
      local texts = {}
      for i, it in ipairs(items) do
         texts[i] = it.text
      end
      for n, m in ipairs(fuzzy_match(texts, query)) do
         out[n] = { item = items[m.idx], idx = m.idx, ranges = m.ranges }
      end
   else
      for i, it in ipairs(items) do
         local s, e = smartcase_find(it.text, query)
         if s then
            out[#out + 1] = { item = it, idx = i, ranges = { { s - 1, e } } }
         end
      end
   end
   return out
end

-- Whether to offer a "Create ..." row: there is a query and no result
-- already has that name.
local function wants_create(opts, results, query)
   if not opts.on_create or query == '' then
      return false
   end
   local q = query:lower()
   for _, r in ipairs(results) do
      if r.item.text:lower() == q or (r.item.name and r.item.name:lower() == q) then
         return false
      end
   end
   return true
end

local function create_item(opts, query)
   local text = '+ ' .. (opts.create_label or 'Create') .. ': ' .. query
   return { text = text, create = true, hl = { { 0, #text, 'TektitePickerCreate' } } }
end

-- Draw result rows ({ item, ranges }) into a list buffer: `pad`, the icon,
-- then the text with its highlights and the matched ranges in `match_hl`.
local function draw(buf, rows, pad, match_hl)
   local lines, marks = {}, {}
   for i, r in ipairs(rows) do
      local prefix = pad
      local icon = r.item.icon
      if icon then
         marks[#marks + 1] = { i - 1, #prefix, #prefix + #icon[1], icon[2] }
         prefix = prefix .. icon[1] .. ' '
      end
      local off = #prefix
      lines[i] = prefix .. (r.item.text:gsub('[\r\n]', ' '))
      for _, h in ipairs(r.item.hl or {}) do
         marks[#marks + 1] = { i - 1, h[1] + off, h[2] + off, h[3] }
      end
      for _, m in ipairs(r.ranges or {}) do
         marks[#marks + 1] = { i - 1, m[1] + off, m[2] + off, match_hl }
      end
   end
   return lines, marks
end

local function set_marks(buf, marks)
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   for _, m in ipairs(marks) do
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, m[1], m[2], {
         end_col = m[3], hl_group = m[4], hl_mode = 'combine', priority = 200,
      })
   end
end

-- Whether pickers open in mini.pick: when it is set up, unless
-- config.picker says 'builtin'.
local warned = false
local function use_mini()
   local want = config.options.picker
   if want == 'builtin' then
      return false
   end
   if _G.MiniPick then
      return true
   end
   if want == 'mini' and not warned then
      warned = true
      util.warn("picker = 'mini' but mini.pick is not set up; using the built-in picker")
   end
   return false
end

-- The picker in mini.pick. tektite keeps its own matching (mini.fuzzy),
-- drawing (icons, highlights, the "Create ..." row) and choosing (notes
-- open in the workspace's note window, not the one mini.pick targets).
local function open_mini(opts)
   local pick = _G.MiniPick
   local dynamic = type(opts.items) == 'function'
   local items, create = {}, nil
   if not dynamic then
      vim.list_extend(items, opts.items)
      if opts.on_create then
         -- A stand-in row: matched and drawn only while there is a name to create.
         create = { text = '', create = true }
         items[#items + 1] = create
      end
   end
   -- item -> matched ranges, and the query they were matched for
   local found, found_for = {}, nil
   local tick
   local pending = false -- the results for the current query have yet to land

   local function match(_, inds, query)
      local q = table.concat(query)
      if dynamic then
         -- Fetch once per query; results land with set_picker_items().
         local now = pick.get_querytick()
         if now == tick then
            -- A key that left the query alone. mini.pick waits for matches
            -- and stops redrawing until it gets some: hand back the ones it
            -- has, unless the results are still on their way.
            if pending then
               return
            end
            return inds
         end
         tick, pending = now, true
         opts.items(q, function(res)
            if tick ~= now then
               return -- a newer query has been sent
            end
            pending = false
            -- Only into this picker: mini.pick may start it later (when one
            -- is open) or resume it, and another may be open by now.
            local active = pick.get_picker_opts()
            if active and active.source.match == match then
               pick.set_picker_items(res, { do_match = false, querytick = now })
            end
         end)
         return
      end
      local res = filter(opts.items, q, opts.fuzzy ~= false)
      local out = {}
      found, found_for = {}, q
      for n, r in ipairs(res) do
         out[n] = r.idx
         found[r.item] = r.ranges
      end
      if wants_create(opts, res, q) then
         out[#out + 1] = #items
      end
      return out
   end

   local function show(buf, shown, query)
      local q = table.concat(query)
      -- mini.pick shows rows it did not match here after its refine action,
      -- and may hand match() a lower-cased query: no ranges for another query.
      local same = found_for and (q == found_for or vim.fn.tolower(q) == found_for)
      local ranges = same and found or {}
      local rows = {}
      for i, item in ipairs(shown) do
         rows[i] = { item = item.create and create_item(opts, q) or item, ranges = ranges[item] }
      end
      local lines, marks = draw(buf, rows, '', 'MiniPickMatchRanges')
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      set_marks(buf, marks)
   end

   -- Act once mini.pick has closed and focus is back in the workspace.
   local function choose(how)
      return function()
         local item = (pick.get_picker_matches() or {}).current
         local q = table.concat(pick.get_picker_query() or {})
         if item and not item.create then
            vim.schedule(function() opts.on_select(item, q, how) end)
         elseif opts.on_create and q ~= '' then
            vim.schedule(function() opts.on_create(q) end)
         end
         return true
      end
   end

   -- tektite's actions take the place of mini.pick's own on the same keys.
   local keys = vim.tbl_extend('force', pick.config.mappings, (vim.b.minipick_config or {}).mappings or {})
   local mappings = {}
   local function bind(name, char, fn)
      if type(char) ~= 'string' or char == '' then
         return
      end
      for builtin, lhs in pairs(keys) do
         if type(lhs) == 'string' and vim.keycode(lhs) == vim.keycode(char) then
            mappings[builtin] = ''
         end
      end
      mappings['tektite_' .. name] = { char = char, func = fn }
   end
   bind('choose', keys.choose, choose('edit'))
   bind('choose_in_split', keys.choose_in_split, choose('split'))
   bind('choose_in_vsplit', keys.choose_in_vsplit, choose('vsplit'))
   bind('choose_in_tabpage', keys.choose_in_tabpage, choose('tab'))
   local n = 0
   for lhs, fn in pairs(opts.keys or {}) do
      n = n + 1
      bind('key_' .. n, lhs, function()
         local q = table.concat(pick.get_picker_query() or {})
         vim.schedule(function() fn(q) end)
         return true
      end)
   end

   pick.start({
      source = {
         name = opts.title or 'Pick',
         -- Set the items and the query at once, not on the next event loop
         -- turn as a plain list would be: keys typed ahead then act on them.
         items = function()
            pick.set_picker_items(items)
            if opts.query and opts.query ~= '' then
               pick.set_picker_query(vim.fn.split(opts.query, '\\zs'))
            end
         end,
         match = match,
         show = show,
         preview = function(buf, item)
            if not item.create then
               pick.default_preview(buf, item)
            end
         end,
         choose = function() end,
      },
      mappings = mappings,
      -- Every query is matched here: the ranges and the "Create ..." row
      -- come from match(), which mini.pick's cache would skip.
      options = { use_cache = false },
   })
end

local function open_builtin(opts)
   local prev_win = vim.api.nvim_get_current_win()
   local cols, lines = vim.o.columns, vim.o.lines
   local width = math.min(math.max(60, math.floor(cols * 0.6)), cols - 4)
   local height = math.max(5, math.min(math.floor(lines * 0.6), lines - 8))
   local row = math.max(0, math.floor((lines - height - 3) / 2) - 1)
   local col = math.floor((cols - width) / 2)

   local ibuf = vim.api.nvim_create_buf(false, true)
   local lbuf = vim.api.nvim_create_buf(false, true)
   for _, b in ipairs({ ibuf, lbuf }) do
      vim.bo[b].bufhidden = 'wipe'
      vim.b[b].minipairs_disable = true
      vim.b[b].minicompletion_disable = true
      vim.b[b].completion = false
   end
   vim.bo[ibuf].filetype = 'tektiteprompt'
   vim.bo[lbuf].filetype = 'tektitepicker'

   local iwin = vim.api.nvim_open_win(ibuf, true, {
      relative = 'editor',
      row = row,
      col = col,
      width = width,
      height = 1,
      style = 'minimal',
      border = 'rounded',
      title = ' ' .. (opts.title or 'Pick') .. ' ',
      title_pos = 'center',
      zindex = 60,
   })
   local lwin = vim.api.nvim_open_win(lbuf, false, {
      relative = 'editor',
      row = row + 3,
      col = col,
      width = width,
      height = height,
      style = 'minimal',
      border = 'rounded',
      focusable = false,
      zindex = 60,
   })
   vim.wo[lwin].cursorline = true
   vim.wo[lwin].winhighlight = 'CursorLine:TektitePickerSel,Normal:NormalFloat'
   vim.wo[iwin].winhighlight = 'Normal:NormalFloat'

   local st = { results = {}, sel = 1, query = opts.query or '', closed = false, gen = 0 }

   local function current()
      local r = st.results[st.sel]
      return r and r.item
   end

   local function render()
      if st.closed then
         return
      end
      local rows = {}
      for i = 1, math.min(#st.results, 2000) do
         rows[i] = st.results[i]
      end
      local out, marks = draw(lbuf, rows, ' ', 'TektitePickerMatch')
      if #out == 0 then
         out = { st.loading and ' …' or ' No matches' }
         marks[#marks + 1] = { 0, 0, #out[1], 'Comment' }
      end
      vim.bo[lbuf].modifiable = true
      vim.api.nvim_buf_set_lines(lbuf, 0, -1, false, out)
      vim.bo[lbuf].modifiable = false
      set_marks(lbuf, marks)
      st.sel = math.max(1, math.min(st.sel, #st.results))
      if vim.api.nvim_win_is_valid(lwin) then
         pcall(vim.api.nvim_win_set_cursor, lwin, { math.max(st.sel, 1), 0 })
      end
      -- Count in the prompt line.
      vim.api.nvim_buf_clear_namespace(ibuf, ns, 0, -1)
      vim.api.nvim_buf_set_extmark(ibuf, ns, 0, 0, {
         virt_text = { { string.format('%d', #st.results), 'Comment' } },
         virt_text_pos = 'right_align',
      })
   end

   local function set_results(res)
      st.results = res
      if wants_create(opts, res, st.query) then
         st.results[#res + 1] = { item = create_item(opts, st.query) }
      end
      st.sel = 1
      render()
   end

   local function update()
      st.query = vim.api.nvim_buf_get_lines(ibuf, 0, 1, false)[1] or ''
      if type(opts.items) == 'function' then
         st.gen = st.gen + 1
         local gen = st.gen
         st.loading = true
         opts.items(st.query, function(items)
            if st.closed or gen ~= st.gen then
               return
            end
            st.loading = false
            set_results(filter(items, '', false))
         end)
      else
         set_results(filter(opts.items, st.query, opts.fuzzy ~= false))
      end
   end

   local function close()
      if st.closed then
         return
      end
      st.closed = true
      vim.cmd('stopinsert')
      for _, w in ipairs({ iwin, lwin }) do
         if vim.api.nvim_win_is_valid(w) then
            vim.api.nvim_win_close(w, true)
         end
      end
      if vim.api.nvim_win_is_valid(prev_win) then
         vim.api.nvim_set_current_win(prev_win)
      end
   end

   local function choose(how)
      local item = current()
      local query = st.query
      close()
      vim.schedule(function()
         if item and item.create then
            opts.on_create(query)
         elseif item then
            opts.on_select(item, query, how or 'edit')
         elseif opts.on_create and query ~= '' then
            opts.on_create(query)
         end
      end)
   end

   local function move(delta)
      local n = #st.results
      if n == 0 then
         return
      end
      st.sel = (st.sel - 1 + delta) % n + 1
      pcall(vim.api.nvim_win_set_cursor, lwin, { st.sel, 0 })
   end

   local map = function(lhs, fn)
      vim.keymap.set({ 'i', 'n' }, lhs, fn, { buffer = ibuf, nowait = true })
   end
   map('<CR>', function() choose('edit') end)
   map('<C-v>', function() choose('vsplit') end)
   map('<C-s>', function() choose('split') end)
   map('<C-t>', function() choose('tab') end)
   map('<Esc>', close)
   map('<C-c>', close)
   map('<Down>', function() move(1) end)
   map('<C-n>', function() move(1) end)
   map('<C-j>', function() move(1) end)
   map('<Tab>', function() move(1) end)
   map('<Up>', function() move(-1) end)
   map('<C-p>', function() move(-1) end)
   map('<C-k>', function() move(-1) end)
   map('<S-Tab>', function() move(-1) end)
   map('<PageDown>', function() move(height) end)
   map('<PageUp>', function() move(-height) end)
   for lhs, fn in pairs(opts.keys or {}) do
      map(lhs, function()
         local q = st.query
         close()
         vim.schedule(function() fn(q) end)
      end)
   end

   vim.api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, {
      buffer = ibuf,
      callback = update,
   })
   vim.api.nvim_create_autocmd('WinLeave', {
      buffer = ibuf,
      once = true,
      callback = function()
         vim.schedule(function()
            if not st.closed then
               close()
            end
         end)
      end,
   })

   vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { st.query })
   vim.cmd('startinsert!')
   update()
   return st
end

function M.open(opts)
   if use_mini() then
      return open_mini(opts)
   end
   return open_builtin(opts)
end

-- Run `cmd` and stream its output lines, cancelling the previous run.
-- Returns a function(query, done) for picker items.
function M.process_source(build_cmd, to_item, opts)
   opts = opts or {}
   local job
   local timer = vim.uv.new_timer()
   return function(query, done)
      if job then
         pcall(job.kill, job, 15)
         job = nil
      end
      timer:stop()
      if query == '' and not opts.allow_empty then
         done({})
         return
      end
      timer:start(opts.debounce or 80, 0, vim.schedule_wrap(function()
         local items = {}
         local this
         this = vim.system(build_cmd(query), { text = true, cwd = opts.cwd }, vim.schedule_wrap(function(res)
            if job ~= this then
               return
            end
            for line in (res.stdout or ''):gmatch('[^\n]+') do
               local it = to_item(line)
               if it then
                  items[#items + 1] = it
                  if #items >= (opts.limit or 2000) then
                     break
                  end
               end
            end
            done(items)
         end))
         job = this
      end))
   end
end

M.smartcase_find = smartcase_find
M.truncate = util.truncate

return M
