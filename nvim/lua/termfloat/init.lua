-- termfloat — run a full-screen terminal program in a floating window.
--
-- Shared by lua/lazygit and lua/yazi. The program outlives its window: hide()
-- closes the float and leaves the job running, show() brings it back as it
-- was. When the program exits, its float and buffer go away with it.
--
--   local float, err = require('termfloat').open({
--      cmd = { 'lazygit' },          -- as for jobstart()
--      cwd = dir, env = { K = 'v' }, -- optional
--      title = 'Lazygit',
--      on_exit = function(code) end, -- once, after the float is gone
--      on_hide = function() end,     -- whenever the float goes away but the job stays
--      hide_on_leave = true,         -- hide when another window gets focus
--   })
--
-- The handle has job, buf, win (nil while hidden) and prev_win (the window it
-- was last opened from), and show(), hide(), close() and visible().

local M = {}

local Float = {}
Float.__index = Float

-- Handles by buffer, so a float opened from another one can find the window
-- underneath both.
local floats = {}

-- A float over most of the editor.
local function float_config(title)
   local cols, lines = vim.o.columns, vim.o.lines - vim.o.cmdheight
   local width = math.max(math.min(cols - 4, math.max(math.floor(cols * 0.9), 40)), 1)
   local height = math.max(math.min(lines - 4, math.max(math.floor(lines * 0.85), 10)), 1)
   return {
      relative = 'editor',
      width = width,
      height = height,
      col = math.max(math.floor((cols - width) / 2), 0),
      row = math.max(math.floor((lines - height) / 2) - 1, 0),
      style = 'minimal',
      title = title and (' ' .. title .. ' ') or nil,
      title_pos = title and 'center' or nil,
   }
end

function Float:visible()
   return self.win ~= nil and vim.api.nvim_win_is_valid(self.win)
end

-- Close the window only. Focus goes back to prev_win if the float had it;
-- when the float is hidden because focus went elsewhere, it stays there.
local function close_win(self)
   local win = self.win
   self.win = nil
   if self.augroup then
      pcall(vim.api.nvim_del_augroup_by_id, self.augroup)
      self.augroup = nil
   end
   if not win or not vim.api.nvim_win_is_valid(win) then
      return
   end
   local focused = vim.api.nvim_get_current_win() == win
   if focused then
      -- Cancels a startinsert that has not taken effect yet, which would
      -- otherwise land in the window underneath.
      vim.cmd.stopinsert()
   end
   pcall(vim.api.nvim_win_close, win, true)
   if focused and self.prev_win and vim.api.nvim_win_is_valid(self.prev_win) then
      vim.api.nvim_set_current_win(self.prev_win)
   end
end

function Float:show()
   if self.exited or not vim.api.nvim_buf_is_valid(self.buf) then
      return
   end
   if self:visible() then
      vim.api.nvim_set_current_win(self.win)
      vim.cmd.startinsert()
      return
   end

   local under = vim.api.nvim_get_current_win()
   local other = floats[vim.api.nvim_win_get_buf(under)]
   if other and other ~= self and other.prev_win then
      under = other.prev_win
   end
   self.prev_win = under

   self.win = vim.api.nvim_open_win(self.buf, true, float_config(self.title))
   vim.wo[self.win].winhighlight = 'NormalFloat:Normal'
   vim.wo[self.win].winfixbuf = true

   self.augroup = vim.api.nvim_create_augroup('termfloat.' .. self.buf, { clear = true })
   vim.api.nvim_create_autocmd('VimResized', {
      group = self.augroup,
      callback = function()
         if self:visible() then
            vim.api.nvim_win_set_config(self.win, float_config(self.title))
         end
      end,
   })
   if self.hide_on_leave then
      vim.api.nvim_create_autocmd('WinLeave', {
         group = self.augroup,
         buffer = self.buf,
         -- Focus has not moved yet, and may only be passing through.
         callback = vim.schedule_wrap(function()
            if self:visible() and vim.api.nvim_get_current_win() ~= self.win then
               self:hide()
            end
         end),
      })
   end
   -- :q and the like, after leaving terminal mode.
   local win = self.win
   vim.api.nvim_create_autocmd('WinClosed', {
      group = self.augroup,
      pattern = tostring(win),
      callback = vim.schedule_wrap(function()
         if self.win == win and not self.exited then
            close_win(self)
            self.on_hide()
         end
      end),
   })
   vim.cmd.startinsert()
end

function Float:hide()
   if not self.win then
      return
   end
   close_win(self)
   if not self.exited then
      self.on_hide()
   end
end

-- Stops the program; the rest happens when it has exited.
function Float:close()
   if not self.exited then
      vim.fn.jobstop(self.job)
   end
end

local function cleanup(self)
   self.exited = true
   close_win(self)
   floats[self.buf] = nil
   if vim.api.nvim_buf_is_valid(self.buf) then
      vim.api.nvim_buf_delete(self.buf, { force = true })
   end
end

function M.open(opts)
   local self = setmetatable({
      buf = vim.api.nvim_create_buf(false, true),
      title = opts.title,
      on_hide = opts.on_hide or function() end,
      hide_on_leave = opts.hide_on_leave ~= false,
      exited = false,
   }, Float)
   vim.bo[self.buf].bufhidden = 'hide'
   floats[self.buf] = self
   self:show()

   -- The float has to be current: jobstart() turns the current buffer into
   -- the terminal, at the current window's size.
   local ok, job = pcall(vim.fn.jobstart, opts.cmd, {
      term = true,
      cwd = opts.cwd,
      env = opts.env,
      on_exit = function(_, code)
         vim.schedule(function()
            if self.exited then
               return
            end
            cleanup(self)
            if opts.on_exit then
               opts.on_exit(code)
            end
         end)
      end,
   })
   if not ok or job <= 0 then
      cleanup(self)
      return nil, ok and ('could not start ' .. tostring(opts.cmd[1])) or tostring(job)
   end
   self.job = job
   return self
end

--- Move out of a window that should keep its buffer (a sidebar, a report, a
--- terminal) to one showing a file, or to a new split if there is none. For
--- opening what was picked in a float in the window underneath.
function M.leave_special_window()
   local function usable(win)
      return not vim.wo[win].winfixbuf
         and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ''
         and vim.api.nvim_win_get_config(win).focusable
   end
   if usable(0) then
      return
   end
   for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if usable(win) then
         return vim.api.nvim_set_current_win(win)
      end
   end
   vim.cmd.new()
end

return M
