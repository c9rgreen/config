-- tektite.workspace — one tab page per vault: the file explorer on the
-- left, notes in the middle (with their open "tabs" in the winbar), and the
-- side panel (outline, backlinks, tags, links) on the right.

local util = require('tektite.util')
local config = require('tektite.config')
local state = require('tektite.state')
local vaultmod = require('tektite.vault')

local M = {}

local spaces = {} -- tabpage -> workspace
M.spaces = spaces

local WS = {}
WS.__index = WS

local special_ft = { tektiteexplorer = true, tektitepanel = true }

function M.current()
   local ws = spaces[vim.api.nvim_get_current_tabpage()]
   if ws and vim.api.nvim_tabpage_is_valid(ws.tab) then
      return ws
   end
end

function M.for_win(win)
   if not vim.api.nvim_win_is_valid(win) then
      return nil
   end
   return spaces[vim.api.nvim_win_get_tabpage(win)]
end

-- The workspace showing `vault_root`, if any.
function M.find(root)
   for tab, ws in pairs(spaces) do
      if vim.api.nvim_tabpage_is_valid(tab) and ws.vault.root == root then
         return ws
      end
   end
end

local function tab_is_empty()
   local wins = vim.tbl_filter(function(w)
      return vim.api.nvim_win_get_config(w).relative == ''
   end, vim.api.nvim_tabpage_list_wins(0))
   if #wins ~= 1 then
      return false
   end
   local buf = vim.api.nvim_win_get_buf(wins[1])
   return vim.api.nvim_buf_get_name(buf) == ''
      and not vim.bo[buf].modified
      and vim.api.nvim_buf_line_count(buf) == 1
      and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ''
end

-- Open (or switch to) the workspace for a vault. `note` is an absolute
-- path to open in it.
function M.open(root, note)
   if vim.fn.isdirectory(root) ~= 1 then
      util.warn('No vault folder at ' .. root)
      return nil
   end
   local vault = vaultmod.get(root)
   local ws = M.find(vault.root)
   if ws then
      vim.api.nvim_set_current_tabpage(ws.tab)
   else
      if not tab_is_empty() then
         vim.cmd('tabnew')
      end
      local scratch = vim.api.nvim_get_current_buf()
      ws = setmetatable({
         tab = vim.api.nvim_get_current_tabpage(),
         vault = vault,
         main = vim.api.nvim_get_current_win(),
         closed = {},
         panel_view = state.vault(vault.root).panel_view or config.options.panel.default,
      }, WS)
      spaces[ws.tab] = ws
      vim.t[ws.tab].tektite_root = vault.root
      vim.cmd('tcd ' .. vim.fn.fnameescape(vault.root))
      if config.options.explorer.enabled then
         ws:open_explorer(false)
      end
      if config.options.panel.enabled then
         ws:open_panel(false)
      end
      vim.api.nvim_set_current_win(ws.main)
      if not note then
         note = ws:initial_note()
      end
      if not note then
         ws:setup_main_win(ws.main)
      end
      -- Drop the empty buffer the tab started with once a note replaces it.
      vim.schedule(function()
         if vim.api.nvim_buf_is_valid(scratch) and vim.api.nvim_buf_get_name(scratch) == ''
            and not vim.bo[scratch].modified and #vim.fn.win_findbuf(scratch) == 0 then
            pcall(vim.api.nvim_buf_delete, scratch, {})
         end
      end)
   end
   if note then
      ws:open_note(note)
   end
   return ws
end

-- The last note opened in this vault, else the most recently edited one.
function WS:initial_note()
   local last = state.vault(self.vault.root).last_note
   if last and self.vault.files[last] then
      return self.vault:path(last)
   end
   local best
   for _, f in ipairs(self.vault:notes()) do
      if not best or f.mtime > best.mtime then
         best = f
      end
   end
   return best and best.path or nil
end

function WS:valid(win)
   return win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_tabpage(win) == self.tab
end

function WS:is_special(win)
   if win == self.explorer or win == self.panel then
      return true
   end
   local buf = vim.api.nvim_win_get_buf(win)
   return special_ft[vim.bo[buf].filetype] or vim.api.nvim_win_get_config(win).relative ~= ''
end

-- The window notes open in. Recreated if it was closed.
function WS:main_win()
   if self:valid(self.main) and not self:is_special(self.main) then
      return self.main
   end
   for _, w in ipairs(vim.api.nvim_tabpage_list_wins(self.tab)) do
      if not self:is_special(w) then
         self.main = w
         return w
      end
   end
   local buf = vim.api.nvim_create_buf(true, false)
   local win
   if self:valid(self.panel) then
      win = vim.api.nvim_open_win(buf, false, { split = 'left', win = self.panel })
   elseif self:valid(self.explorer) then
      win = vim.api.nvim_open_win(buf, false, { split = 'right', win = self.explorer })
   else
      win = vim.api.nvim_get_current_win()
   end
   self.main = win
   self:setup_main_win(win)
   return win
end

function WS:setup_main_win(win)
   if self.focus then
      return
   end
   vim.wo[win].winbar = "%!v:lua.require'tektite.tabs'.winbar()"
end

-- Open a note (absolute path or vault rel) in the main window.
-- opts: how (edit|split|vsplit|tab), lnum, heading, block.
function WS:open_note(target, opts)
   opts = opts or {}
   local path = target
   if not vim.startswith(target, '/') and not target:match('^%a:[/\\]') then
      path = self.vault:path(target)
   end
   local win = self:main_win()
   vim.api.nvim_set_current_win(win)
   local cmd = ({ split = 'split', vsplit = 'vsplit', tab = 'tabedit' })[opts.how] or 'edit'
   local cur = vim.api.nvim_buf_get_name(0)
   if cmd ~= 'edit' or util.normalize(cur) ~= util.normalize(path) then
      local ok, err = pcall(vim.cmd, cmd .. ' ' .. vim.fn.fnameescape(path))
      if not ok then
         util.warn(tostring(err))
         return
      end
   end
   if cmd ~= 'tabedit' then
      self.main = vim.api.nvim_get_current_win()
      self:setup_main_win(self.main)
   end
   local buf = vim.api.nvim_get_current_buf()
   local lnum = opts.lnum
   if not lnum and (opts.heading or opts.block) then
      lnum = require('tektite.note').find_anchor(buf, opts.heading, opts.block)
   end
   if lnum then
      pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
      vim.cmd('normal! zv')
   end
   local rel = self.vault:rel(path)
   if rel and self.vault.files[rel] and rel:match('%.md$') then
      state.set(self.vault.root, 'last_note', rel)
   end
end

-- The vault rel of the note in the main window, if it is one.
function WS:current_rel()
   local win = self:main_win()
   local buf = vim.api.nvim_win_get_buf(win)
   local name = vim.api.nvim_buf_get_name(buf)
   if name == '' then
      return nil, buf
   end
   local rel = self.vault:rel(name)
   return rel, buf
end

----------------------------------------------------------------------------
-- Sidebars
----------------------------------------------------------------------------

local function setup_sidebar(win)
   local wo = vim.wo[win]
   wo.number = false
   wo.relativenumber = false
   wo.signcolumn = 'no'
   wo.foldcolumn = '0'
   wo.statuscolumn = ''
   wo.spell = false
   wo.list = false
   wo.wrap = false
   wo.cursorline = true
   wo.winfixwidth = true
   wo.winfixbuf = true
   wo.colorcolumn = ''
   wo.statusline = "%!v:lua.require'tektite.workspace'.sidebar_status()"
end

function WS:open_explorer(focus)
   if self:valid(self.explorer) then
      if focus then
         vim.api.nvim_set_current_win(self.explorer)
      end
      return
   end
   local explorer = require('tektite.explorer')
   local buf = explorer.buffer(self)
   self.explorer = vim.api.nvim_open_win(buf, focus or false, {
      split = 'left',
      win = -1,
      width = config.options.explorer.width,
   })
   setup_sidebar(self.explorer)
   explorer.render(self)
end

function WS:close_explorer()
   if self:valid(self.explorer) then
      vim.api.nvim_win_close(self.explorer, true)
   end
   self.explorer = nil
end

function WS:open_panel(focus)
   if self:valid(self.panel) then
      if focus then
         vim.api.nvim_set_current_win(self.panel)
      end
      return
   end
   local panel = require('tektite.panel')
   local buf = panel.buffer(self)
   self.panel = vim.api.nvim_open_win(buf, focus or false, {
      split = 'right',
      win = -1,
      width = config.options.panel.width,
   })
   setup_sidebar(self.panel)
   vim.wo[self.panel].wrap = true
   vim.wo[self.panel].linebreak = true
   vim.wo[self.panel].winbar = "%!v:lua.require'tektite.panel'.winbar()"
   panel.render(self)
end

function WS:close_panel()
   if self:valid(self.panel) then
      vim.api.nvim_win_close(self.panel, true)
   end
   self.panel = nil
end

function WS:toggle_left()
   if self:valid(self.explorer) then
      self:close_explorer()
   else
      local cur = vim.api.nvim_get_current_win()
      self:open_explorer(false)
      vim.api.nvim_set_current_win(cur)
   end
end

function WS:toggle_right()
   if self:valid(self.panel) then
      self:close_panel()
   else
      local cur = vim.api.nvim_get_current_win()
      self:open_panel(false)
      vim.api.nvim_set_current_win(cur)
   end
end

-- Focus mode: hide the sidebars, tabs, statusline and tabline so only the
-- note is left; toggling again puts everything back.
function WS:toggle_focus()
   local main = self:main_win()
   if self.focus then
      local f = self.focus
      self.focus = nil
      vim.o.laststatus = f.laststatus
      vim.o.showtabline = f.showtabline
      if self:valid(main) then
         vim.wo[main].winbar = f.winbar
         vim.wo[main].number = f.number
      end
      if f.left then
         self:open_explorer(false)
      end
      if f.right then
         self:open_panel(false)
      end
      vim.api.nvim_set_current_win(main)
      return
   end
   self.focus = {
      left = self:valid(self.explorer),
      right = self:valid(self.panel),
      laststatus = vim.o.laststatus,
      showtabline = vim.o.showtabline,
      winbar = vim.wo[main].winbar,
      number = vim.wo[main].number,
   }
   self:close_explorer()
   self:close_panel()
   vim.wo[main].winbar = ''
   vim.wo[main].number = false
   vim.o.laststatus = 0
   vim.o.showtabline = 0
   vim.api.nvim_set_current_win(main)
end

-- Move focus between explorer, note and panel.
function WS:cycle_pane(delta)
   local order = {}
   if self:valid(self.explorer) then
      order[#order + 1] = self.explorer
   end
   order[#order + 1] = self:main_win()
   if self:valid(self.panel) then
      order[#order + 1] = self.panel
   end
   local cur = vim.api.nvim_get_current_win()
   local idx = 1
   for i, w in ipairs(order) do
      if w == cur then
         idx = i
      end
   end
   vim.api.nvim_set_current_win(order[(idx - 1 + delta) % #order + 1])
end

function WS:refresh_views()
   if self:valid(self.explorer) then
      require('tektite.explorer').render(self)
   end
   if self:valid(self.panel) then
      require('tektite.panel').render(self)
   end
end

----------------------------------------------------------------------------
-- Sidebar statusline: key hints for the focused pane.
----------------------------------------------------------------------------

-- Each hint is also a click target: fn(ws, button) runs the key's action,
-- with button 'r' for a right click.
local hints = {
   tektiteexplorer = {
      { '/', 'filter', function(ws)
         vim.api.nvim_set_current_win(ws.explorer)
         require('tektite.explorer').filter(ws)
      end },
      { 's', 'sort', function(ws, button) require('tektite.explorer').cycle_sort(ws, button == 'r' and -1 or 1) end },
      { '?', 'help', function() require('tektite.help').show('explorer') end },
   },
   tektitepanel = {
      { '< >', 'view', function(ws, button) require('tektite.panel').cycle(ws, button == 'r' and -1 or 1) end },
      { 'q', 'close', function(ws) ws:close_panel() end },
      { '?', 'help', function() require('tektite.help').show('panel') end },
   },
}
-- Click ids: the hint at hint_ids[id].
local hint_ids = {}
for _, list in pairs(hints) do
   for _, h in ipairs(list) do
      hint_ids[#hint_ids + 1] = h
      h.id = #hint_ids
   end
end

function _G.TektiteHintClick(id, _, button)
   local ws = M.current()
   local h = hint_ids[id]
   if ws and h and (button == 'l' or button == 'r') then
      h[3](ws, button)
   end
end

function M.sidebar_status()
   local win = vim.g.statusline_winid
   local buf = vim.api.nvim_win_get_buf(win)
   local ft = vim.bo[buf].filetype
   local ws = M.for_win(win)
   if not config.options.hints or not ws then
      return ''
   end
   local out = {}
   for _, h in ipairs(hints[ft] or {}) do
      out[#out + 1] = string.format('%%%d@v:lua.TektiteHintClick@%%#TektiteHintKey#%s%%#TektiteHint# %s%%X', h.id, h[1], h[2])
   end
   return ' ' .. table.concat(out, '  ') .. '%#TektiteHint#'
end

----------------------------------------------------------------------------
-- Autocommands
----------------------------------------------------------------------------

local function cleanup()
   for tab, ws in pairs(spaces) do
      if not vim.api.nvim_tabpage_is_valid(tab) then
         spaces[tab] = nil
         if not M.find(ws.vault.root) then
            ws.vault:close()
         end
      end
   end
end

function WS:fix_widths()
   for _, w in ipairs({ self.explorer, self.panel }) do
      if self:valid(w) then
         local width = w == self.explorer and config.options.explorer.width or config.options.panel.width
         pcall(vim.api.nvim_win_set_width, w, width)
      end
   end
end

local function deleted(buf)
   return not vim.api.nvim_buf_is_valid(buf) or not vim.bo[buf].buflisted
end

-- After a window closes, close the workspace tab when only its sidebars
-- are left (or quit, when it is the last tab). When the note window went
-- because its buffer was deleted (:bd from a mapping, a plugin), put the
-- window back instead: deleting a note must not change the layout.
local function check_only_sidebars(closed)
   for tab, ws in pairs(spaces) do
      if vim.api.nvim_tabpage_is_valid(tab) then
         local normal = 0
         for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
            if not ws:is_special(w) then
               normal = normal + 1
            end
         end
         if normal == 0 and closed and closed.tab == tab and deleted(closed.buf) then
            local cur = vim.api.nvim_get_current_tabpage()
            vim.api.nvim_set_current_tabpage(tab)
            local win = ws:main_win()
            local tabs = require('tektite.tabs')
            local nxt = tabs.list(ws)[1]
            vim.api.nvim_win_set_buf(win, nxt or vim.api.nvim_create_buf(true, false))
            ws:fix_widths()
            vim.api.nvim_set_current_win(win)
            if cur ~= tab and vim.api.nvim_tabpage_is_valid(cur) then
               vim.api.nvim_set_current_tabpage(cur)
            end
         elseif normal == 0 then
            if #vim.api.nvim_list_tabpages() > 1 then
               local cur = vim.api.nvim_get_current_tabpage()
               vim.api.nvim_set_current_tabpage(tab)
               vim.cmd('tabclose')
               if vim.api.nvim_tabpage_is_valid(cur) then
                  vim.api.nvim_set_current_tabpage(cur)
               end
            else
               vim.cmd('confirm qall')
            end
         end
      end
   end
   cleanup()
end

-- :bdelete / :bwipeout / :bunload, abbreviated as Vim allows.
local bufcmds = { { 'bdelete', 2 }, { 'bwipeout', 2 }, { 'bunload', 3 } }

-- Parse a typed buffer-delete command. Returns cmd, bang, buf when it names
-- one buffer (or none, meaning the current one).
local function parse_bufcmd(line)
   local name, bang, arg = line:match('^[%s:]*(%a+)(!?)%s*(.-)%s*$')
   if not name then
      return
   end
   local cmd
   for _, c in ipairs(bufcmds) do
      if #name >= c[2] and vim.startswith(c[1], name) then
         cmd = c[1]
      end
   end
   if not cmd or arg:find('%s') or arg:find('|', 1, true) then
      return
   end
   local buf
   if arg == '' then
      buf = vim.api.nvim_get_current_buf()
   elseif arg:match('^%d+$') then
      buf = tonumber(arg)
   else
      buf = vim.fn.bufnr(arg)
   end
   if buf and buf > 0 and vim.api.nvim_buf_is_valid(buf) then
      return cmd, bang, buf
   end
end

-- Typed :bd of a note shown in a workspace: Vim would close every window
-- showing it. Run it ourselves after showing another tab in those windows.
local function intercept_bufcmd()
   if vim.v.event.abort or vim.fn.getcmdtype() ~= ':' then
      return
   end
   local ws = M.current()
   if not ws then
      return
   end
   local line = vim.fn.getcmdline()
   local cmd, bang, buf = parse_bufcmd(line)
   if not cmd or not vim.bo[buf].buflisted then
      return
   end
   if bang == '' and vim.bo[buf].modified then
      return -- Vim refuses (E89) without touching windows
   end
   local shown = false
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.api.nvim_win_get_tabpage(win) == ws.tab and not ws:is_special(win) then
         shown = true
      end
   end
   if not shown then
      return
   end
   vim.cmd('let v:event.abort = v:true')
   vim.fn.histadd(':', line)
   vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(buf) or not ws:valid(ws:main_win()) then
         return
      end
      require('tektite.tabs').swap_out(ws, buf)
      local ok, err = pcall(vim.cmd, cmd .. bang .. ' ' .. buf)
      if not ok then
         vim.api.nvim_echo({ { (tostring(err):gsub('^Vim%(%a+%):', '')), 'ErrorMsg' } }, true, {})
      end
   end)
end

function M.setup_autocmds()
   local group = vim.api.nvim_create_augroup('tektite.workspace', { clear = true })

   vim.api.nvim_create_autocmd('WinEnter', {
      group = group,
      callback = function()
         local ws = M.current()
         local win = vim.api.nvim_get_current_win()
         if ws and not ws:is_special(win) then
            ws.main = win
         end
      end,
   })

   vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWinEnter' }, {
      group = group,
      callback = function(ev)
         local ws = M.current()
         if not ws then
            return
         end
         local name = vim.api.nvim_buf_get_name(ev.buf)
         local win = vim.api.nvim_get_current_win()
         if name ~= '' and ws.vault:rel(name) and name:match('%.md$') then
            require('tektite.note').attach(ev.buf, ws.vault)
            if not ws:is_special(win) then
               ws:setup_main_win(win)
               require('tektite.note').apply_window(win, ev.buf)
            end
         elseif not ws:is_special(win) and not vim.b[ev.buf].tektite_global
            and vim.bo[ev.buf].buftype == ''
            and (name == '' or ws.vault:rel(name)) then
            -- Empty buffers (left by closing the last tab) and other vault
            -- files get the workspace keys too, so the sidebars can always
            -- be toggled back.
            vim.b[ev.buf].tektite_global = true
            require('tektite.actions').map_scope(ev.buf, 'global')
         end
         if ev.event == 'BufEnter' and not ws:is_special(win) then
            ws:refresh_views()
         end
      end,
   })

   vim.api.nvim_create_autocmd('WinClosed', {
      group = group,
      callback = function(ev)
         local win = tonumber(ev.match)
         local closed
         if win and vim.api.nvim_win_is_valid(win) then
            local tab = vim.api.nvim_win_get_tabpage(win)
            local ws = spaces[tab]
            if ws and not ws:is_special(win) then
               closed = { tab = tab, buf = ev.buf }
            end
         end
         vim.schedule(function() check_only_sidebars(closed) end)
      end,
   })

   vim.api.nvim_create_autocmd('CmdlineLeave', {
      group = group,
      pattern = ':',
      callback = intercept_bufcmd,
   })

   vim.api.nvim_create_autocmd('TabClosed', {
      group = group,
      callback = function()
         vim.schedule(cleanup)
      end,
   })

   vim.api.nvim_create_autocmd('User', {
      group = group,
      pattern = 'TektiteIndexChanged',
      callback = function(ev)
         for _, ws in pairs(spaces) do
            if vim.api.nvim_tabpage_is_valid(ws.tab) and ws.vault.root == (ev.data or {}).root then
               ws:refresh_views()
            end
         end
      end,
   })

   vim.api.nvim_create_autocmd('VimLeavePre', {
      group = group,
      callback = function()
         state.flush()
      end,
   })

   vim.api.nvim_create_autocmd('VimResized', {
      group = group,
      callback = function()
         for _, ws in pairs(spaces) do
            ws:fix_widths()
         end
      end,
   })
end

M._parse_bufcmd = parse_bufcmd

return M
