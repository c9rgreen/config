-- tektite.picker — a small fuzzy picker in two floats: a prompt line and a
-- result list. Used by the quick switcher, vault search, find in note,
-- command palette and theme picker.
--
-- picker.open({
--    title = 'Quick switcher',
--    items = { { text = '...', ... } } | function(query, done),
--    fuzzy = true,           -- fuzzy-filter static items (else substring)
--    on_select = function(item, query, how) end,  -- how: edit|split|vsplit|tab
--    on_create = function(query) end,              -- offers "Create ..." row
--    create_label = 'Create note',
--    on_move = function(item) end,
--    on_cancel = function() end,
--    keys = { ['<C-f>'] = function(query) end },   -- extra prompt keys
--    query = 'initial text',
-- })
--
-- Item fields: text (shown and matched), hl ({ {s, e, group} } byte
-- ranges into text, 0-based end-exclusive), icon ({ glyph, group }, drawn
-- before text and not matched), and anything the caller needs.

local util = require('tektite.util')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.picker')

local function smartcase_find(text, query)
   if query:find('%u') then
      return text:find(query, 1, true)
   end
   return text:lower():find(query:lower(), 1, true)
end

-- Filter items by query; returns list of { item, positions }.
local function filter(items, query, fuzzy)
   if query == '' then
      local out = {}
      for i, it in ipairs(items) do
         out[i] = { item = it }
      end
      return out
   end
   if fuzzy then
      local keyed = {}
      for i, it in ipairs(items) do
         keyed[i] = { text = it.text, idx = i }
      end
      local res = vim.fn.matchfuzzypos(keyed, query, { key = 'text', limit = 1000 })
      local out = {}
      for i, m in ipairs(res[1]) do
         out[i] = { item = items[m.idx], positions = res[2][i] }
      end
      return out
   end
   local out = {}
   for _, it in ipairs(items) do
      local s, e = smartcase_find(it.text, query)
      if s then
         local pos = {}
         local cs = vim.fn.charidx(it.text, s - 1)
         local ce = vim.fn.charidx(it.text, e - 1)
         for c = cs, ce do
            pos[#pos + 1] = c
         end
         out[#out + 1] = { item = it, positions = pos }
      end
   end
   return out
end

function M.open(opts)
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
      local out, marks = {}, {}
      for i, r in ipairs(st.results) do
         if i > 2000 then
            break
         end
         local prefix = ' '
         local icon = r.item.icon
         if icon then
            marks[#marks + 1] = { i - 1, #prefix, #prefix + #icon[1], icon[2] }
            prefix = prefix .. icon[1] .. ' '
         end
         local off = #prefix
         out[i] = prefix .. r.item.text:gsub('\n', ' ')
         for _, h in ipairs(r.item.hl or {}) do
            marks[#marks + 1] = { i - 1, h[1] + off, h[2] + off, h[3] }
         end
         for _, p in ipairs(r.positions or {}) do
            local bs = vim.str_byteindex(r.item.text, 'utf-32', p, false)
            local be = vim.str_byteindex(r.item.text, 'utf-32', p + 1, false)
            marks[#marks + 1] = { i - 1, bs + off, be + off, 'TektitePickerMatch' }
         end
      end
      if #out == 0 then
         out = { st.loading and ' …' or ' No matches' }
         marks[#marks + 1] = { 0, 0, #out[1], 'Comment' }
      end
      vim.bo[lbuf].modifiable = true
      vim.api.nvim_buf_set_lines(lbuf, 0, -1, false, out)
      vim.bo[lbuf].modifiable = false
      vim.api.nvim_buf_clear_namespace(lbuf, ns, 0, -1)
      for _, m in ipairs(marks) do
         pcall(vim.api.nvim_buf_set_extmark, lbuf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = 200 })
      end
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
      if opts.on_move and current() then
         opts.on_move(current())
      end
   end

   local function set_results(res)
      st.results = res
      if opts.on_create and st.query ~= '' then
         local exact = false
         for _, r in ipairs(res) do
            if r.item.text:lower() == st.query:lower() or (r.item.name and r.item.name:lower() == st.query:lower()) then
               exact = true
               break
            end
         end
         if not exact then
            local label = (opts.create_label or 'Create') .. ': ' .. st.query
            table.insert(st.results, #res == 0 and 1 or #res + 1, {
               item = { text = '+ ' .. label, create = true, hl = { { 0, #label + 2, 'TektitePickerCreate' } } },
            })
         end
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
      if opts.on_move and current() then
         opts.on_move(current())
      end
   end

   local function cancel()
      close()
      if opts.on_cancel then
         vim.schedule(opts.on_cancel)
      end
   end

   local map = function(lhs, fn)
      vim.keymap.set({ 'i', 'n' }, lhs, fn, { buffer = ibuf, nowait = true })
   end
   map('<CR>', function() choose('edit') end)
   map('<C-v>', function() choose('vsplit') end)
   map('<C-s>', function() choose('split') end)
   map('<C-t>', function() choose('tab') end)
   map('<Esc>', cancel)
   map('<C-c>', cancel)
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
               cancel()
            end
         end)
      end,
   })

   vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { st.query })
   vim.cmd('startinsert!')
   update()
   return st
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
