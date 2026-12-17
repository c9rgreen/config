-- tektite.mouse — right-click menus and the right, middle and Ctrl clicks
-- of the workspace windows.
--
-- A mouse mapping runs in the buffer that has focus, not the one clicked,
-- so every workspace buffer maps the same keys to `dispatch`, which hands
-- the click to the handlers of the window under the mouse.

local config = require('tektite.config')

local M = {}

local menu_name = ']Tektite'
local menu_fns = {}
local by_buf = {}
local note_handlers

local buttons = {
   right = '<RightMouse>',
   middle = '<MiddleMouse>',
   ctrl = '<C-LeftMouse>',
}

function M.enabled()
   return config.options.mouse ~= false
end

-- The mouse position when it is over a window's text, else nil (on a
-- winbar, statusline, separator or the command line).
function M.over_text()
   local pos = vim.fn.getmousepos()
   if pos.winid ~= 0 and pos.line > 0 then
      return pos
   end
end

-- Escape a menu label: \, space, . and | take a backslash, & doubles.
local function escape(s)
   return (s:gsub('[\\ .|]', '\\%0'):gsub('&', '&&'))
end

-- Define the context menu. `items` holds { label, fn } entries and '-'
-- separators.
function M.define(items)
   vim.cmd('silent! aunmenu ' .. menu_name)
   menu_fns = {}
   for i, item in ipairs(items) do
      if item == '-' then
         vim.cmd(string.format('anoremenu %s.-sep%d- <Nop>', menu_name, i))
      else
         menu_fns[i] = item[2]
         vim.cmd(string.format('anoremenu <silent> %s.%s <Cmd>lua require("tektite.mouse").run(%d)<CR>', menu_name, escape(item[1]), i))
      end
   end
end

-- Run the menu entry `i`.
function M.run(i)
   local fn = menu_fns[i]
   if fn then
      fn()
   end
end

-- Show a context menu at the mouse.
function M.popup(items)
   M.define(items)
   vim.cmd('popup! ' .. menu_name)
end

-- Click handlers for a buffer: { right = fn, middle = fn, ctrl = fn }. A
-- handler gets the mouse position; returning false passes the click on to
-- Neovim.
function M.register(buf, handlers)
   buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
   by_buf[buf] = handlers
   vim.api.nvim_create_autocmd('BufWipeout', {
      buffer = buf,
      once = true,
      callback = function() by_buf[buf] = nil end,
   })
end

-- The click handlers for every note buffer.
function M.register_notes(handlers)
   note_handlers = handlers
end

local function pass(button)
   vim.api.nvim_feedkeys(vim.keycode(buttons[button]), 'n', false)
end

-- The click handlers of a buffer, if it is a workspace buffer.
function M.handlers(buf)
   return by_buf[buf] or (vim.b[buf].tektite_root and note_handlers) or nil
end

function M.dispatch(button)
   local pos = M.over_text()
   local handlers = pos and M.handlers(vim.api.nvim_win_get_buf(pos.winid))
   local fn = handlers and handlers[button]
   if not fn then
      pass(button)
      return
   end
   -- Focus the window and place the cursor, as a left click would.
   vim.api.nvim_set_current_win(pos.winid)
   vim.cmd.normal({ args = { vim.keycode('<LeftMouse><LeftRelease>') }, bang = true })
   if fn(pos) == false then
      pass(button)
   end
end

-- Map the dispatched clicks in a workspace buffer.
function M.map(buf)
   if not M.enabled() then
      return
   end
   for button, lhs in pairs(buttons) do
      vim.keymap.set('n', lhs, function() M.dispatch(button) end, { buffer = buf, desc = 'tektite: mouse' })
   end
end

-- Copy text to the clipboard and the unnamed register.
function M.copy(text)
   vim.fn.setreg('+', text)
   vim.fn.setreg('"', text)
   require('tektite.util').notify('Copied ' .. text)
end

return M
