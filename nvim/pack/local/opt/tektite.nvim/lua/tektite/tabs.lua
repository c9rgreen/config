-- tektite.tabs — the notes open in a workspace, shown as tabs in the note
-- window's winbar (click to switch, middle-click to close), with the
-- reading/editing mode, word count and backlink count on the right.

local M = {}

local function ws_mod()
   return require('tektite.workspace')
end

-- Listed buffers of files inside the workspace's vault, in buffer order.
function M.list(ws)
   local out = {}
   for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.bo[buf].buflisted then
         local name = vim.api.nvim_buf_get_name(buf)
         if name ~= '' and ws.vault:rel(name) then
            out[#out + 1] = buf
         end
      end
   end
   return out
end

local words_cache = {}
local function word_count(buf)
   local tick = vim.b[buf].changedtick
   local c = words_cache[buf]
   if c and c.tick == tick then
      return c.n
   end
   local n = 0
   for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      for _ in line:gmatch('%S+') do
         n = n + 1
      end
   end
   words_cache[buf] = { tick = tick, n = n }
   return n
end
M.word_count = word_count

-- "READING · 312 words · 4 backlinks" for a note buffer.
function M.status(buf, ws)
   ws = ws or ws_mod().current()
   if not ws then
      return ''
   end
   local rel = ws.vault:rel(vim.api.nvim_buf_get_name(buf))
   if not rel then
      return ''
   end
   local parts = {}
   local mode = vim.b[buf].tektite_mode
   if mode then
      parts[#parts + 1] = mode:upper()
   end
   local w = word_count(buf)
   parts[#parts + 1] = w .. (w == 1 and ' word' or ' words')
   local b = #ws.vault:backlinks(rel)
   parts[#parts + 1] = b .. (b == 1 and ' backlink' or ' backlinks')
   return table.concat(parts, ' · ')
end

function M.winbar()
   local win = vim.g.statusline_winid
   local ws = ws_mod().for_win(win)
   if not ws then
      return ''
   end
   local cur = vim.api.nvim_win_get_buf(win)
   local bar = require('tektite.bar')
   local out, items = {}, {}
   for _, buf in ipairs(M.list(ws)) do
      local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ':t:r')
      name = name:gsub('%%', '%%%%')
      local hl = buf == cur and '%#TektiteTabActive#' or '%#TektiteTab#'
      local mark = vim.bo[buf].modified and ' ●' or ''
      local icon = require('tektite.icons').file(vim.api.nvim_buf_get_name(buf))
      if icon then
         name = icon .. ' ' .. name
      end
      out[#out + 1] = string.format('%s%%%d@v:lua.TektiteTabClick@ %s%s %%X', hl, buf, name, mark)
      items[#items + 1] = { text = name .. mark, active = buf == cur, click = ('%%%d@v:lua.TektiteTabClick@'):format(buf) }
   end
   local status = M.status(cur, ws):gsub('%%', '%%%%')
   if bar.enabled() then
      return bar.tabs(items) .. '%<%=' .. (status ~= '' and bar.tail(status) or '')
   end
   return table.concat(out, '%#TektiteTabFill#') .. '%#TektiteTabFill#%<%=%#TektiteStatus# ' .. status .. ' '
end

-- The right-click menu of a tab.
function M.context_menu(ws, buf)
   local mouse = require('tektite.mouse')
   local rel = ws.vault:rel(vim.api.nvim_buf_get_name(buf))
   local items = {
      { 'Close', function() M.close(ws, buf) end },
      { 'Close others', function() M.close_others(ws, buf) end },
   }
   if rel then
      items[#items + 1] = '-'
      items[#items + 1] = { 'Reveal in explorer', function() require('tektite.explorer').reveal(ws, rel) end }
      items[#items + 1] = { 'Copy path', function() mouse.copy(rel) end }
      items[#items + 1] = { 'Copy wikilink', function() mouse.copy('[[' .. ws.vault:link_text(rel) .. ']]') end }
   end
   mouse.popup(items)
end

-- Click handler for the winbar tabs: left switches, middle closes, right
-- opens the tab's menu.
function _G.TektiteTabClick(buf, _, button)
   local ws = ws_mod().current()
   if not ws or not vim.api.nvim_buf_is_valid(buf) then
      return
   end
   if button == 'm' then
      M.close(ws, buf)
   elseif button == 'r' then
      if require('tektite.mouse').enabled() then
         M.context_menu(ws, buf)
      end
   else
      local win = ws:main_win()
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_win_set_buf(win, buf)
   end
end

function M.step(ws, delta)
   local list = M.list(ws)
   if #list == 0 then
      return
   end
   local win = ws:main_win()
   local cur = vim.api.nvim_win_get_buf(win)
   local idx = 0
   for i, b in ipairs(list) do
      if b == cur then
         idx = i
      end
   end
   local nxt = list[(idx - 1 + delta) % #list + 1]
   vim.api.nvim_set_current_win(win)
   vim.api.nvim_win_set_buf(win, nxt)
end

-- Close a note tab: save it (auto_save) and drop the buffer, keeping the
-- window by showing the neighbouring tab.
function M.close(ws, buf)
   buf = buf or vim.api.nvim_win_get_buf(ws:main_win())
   if vim.bo[buf].modified then
      local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ':t')
      local save = require('tektite.config').options.auto_save
      if not save then
         local choice = vim.fn.confirm('Save changes to ' .. name .. '?', '&Save\n&Discard\n&Cancel', 3)
         if choice ~= 1 and choice ~= 2 then
            return
         end
         save = choice == 1
      end
      if save then
         vim.api.nvim_buf_call(buf, function() vim.cmd('silent! update') end)
         -- A write can fail (a moved folder, a read-only file), and the buffer
         -- is deleted by force below, so ask before the edits are lost.
         if vim.bo[buf].modified
            and vim.fn.confirm('Could not save ' .. name .. '. Discard changes?', '&Discard\n&Cancel', 2) ~= 1
         then
            return
         end
      end
   end
   M.swap_out(ws, buf)
   pcall(vim.api.nvim_buf_delete, buf, { force = true })
end

-- Close every tab but `keep`, showing it.
function M.close_others(ws, keep)
   local win = ws:main_win()
   vim.api.nvim_set_current_win(win)
   vim.api.nvim_win_set_buf(win, keep)
   for _, b in ipairs(M.list(ws)) do
      if b ~= keep then
         M.close(ws, b)
      end
   end
end

-- The tab to show in place of buf: its right neighbour, else its left one.
function M.replacement(ws, buf)
   local list = M.list(ws)
   for i, b in ipairs(list) do
      if b == buf then
         return list[i + 1] or list[i - 1]
      end
   end
   return list[1] ~= buf and list[1] or nil
end

-- Show another tab (or an empty buffer) in every workspace window that shows
-- buf, so deleting buf closes no windows. Remembers buf for reopen.
function M.swap_out(ws, buf)
   local replacement = M.replacement(ws, buf)
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.api.nvim_win_get_tabpage(win) == ws.tab and not ws:is_special(win) then
         if not replacement then
            replacement = vim.api.nvim_create_buf(true, false)
         end
         vim.api.nvim_win_set_buf(win, replacement)
      end
   end
   local name = vim.api.nvim_buf_get_name(buf)
   if name ~= '' and ws.closed[#ws.closed] ~= name then
      table.insert(ws.closed, name)
   end
end

function M.reopen(ws)
   local path = table.remove(ws.closed)
   if path then
      ws:open_note(path)
   else
      require('tektite.util').notify('No closed tabs to reopen')
   end
end

return M
