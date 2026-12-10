-- cmdkeys: macOS-style Command-key mappings.
--
-- Only uses keys that Ghostty, Rex, and macOS leave unbound, so no terminal
-- or system shortcut is overridden. Neovim receives Command as <D-…> through
-- the kitty keyboard protocol. Shifted keys are written as <D-O>, which is
-- what <D-S-o> normalizes to.
--
-- Pickers and the explorer use mini.pick, mini.extra, and mini.files when they
-- are loaded, with built-in fallbacks otherwise.

local M = {}

local function map(modes, lhs, rhs, desc)
   vim.keymap.set(modes, lhs, rhs, { desc = desc })
end

-- Jump to a line number entered at a prompt. Uses G so the jump is recorded
-- in the jumplist, and so out-of-range numbers clamp to the last line.
local function go_to_line()
   vim.ui.input({ prompt = 'Go to line: ' }, function(input)
      local lnum = tonumber(input)
      if lnum and lnum >= 1 then
         vim.cmd.normal({ math.floor(lnum) .. 'G', bang = true })
      end
   end)
end

-- Toggle mini.files at the current file, like a sidebar.
local function toggle_explorer()
   if not _G.MiniFiles then
      return vim.cmd.Explore()
   end
   -- close() returns nil when there was nothing to close, and false when the
   -- user cancelled the close over pending file operations.
   if MiniFiles.close() == nil then
      local path = vim.api.nvim_buf_get_name(0)
      MiniFiles.open(vim.uv.fs_stat(path) and path or nil)
   end
end

local function file_picker()
   if _G.MiniPick then
      MiniPick.builtin.files()
   else
      vim.api.nvim_feedkeys(vim.keycode(':find '), 'n', false)
   end
end

local function symbol_picker()
   if _G.MiniExtra then
      MiniExtra.pickers.lsp({ scope = 'document_symbol' })
   else
      vim.lsp.buf.document_symbol()
   end
end

local function diagnostics()
   if _G.MiniExtra then
      MiniExtra.pickers.diagnostic()
   else
      vim.diagnostic.setqflist()
   end
end

local function explorer_picker()
   if _G.MiniExtra then
      MiniExtra.pickers.explorer()
   else
      toggle_explorer()
   end
end

-- Highlight every occurrence of the word under the cursor, or of the visual
-- selection, without moving. Follow with cgn and . to change them one by one.
local function highlight_occurrences()
   local pattern
   local mode = vim.fn.mode()
   if mode == 'v' or mode == 'V' or mode == '\22' then
      local lines = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = mode })
      vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
      pattern = '\\V' .. table.concat(vim.tbl_map(function(l)
         return vim.fn.escape(l, '\\')
      end, lines), '\\n')
   else
      local word = vim.fn.expand('<cword>')
      if word == '' then
         return
      end
      pattern = '\\V\\<' .. vim.fn.escape(word, '\\') .. '\\>'
   end
   vim.fn.setreg('/', pattern)
   vim.fn.histadd('/', pattern)
   -- Setting 'hlsearch' also undoes a previous :nohlsearch.
   vim.o.hlsearch = true
end

-- Replace literal text across the project. ripgrep finds the files, then each
-- one is substituted with confirmation and saved.
local function replace_in_files()
   if vim.fn.executable('rg') == 0 then
      return vim.notify('cmdkeys: replace in files needs ripgrep', vim.log.levels.ERROR)
   end
   vim.ui.input({ prompt = 'Find in files: ', default = vim.fn.expand('<cword>') }, function(find)
      if not find or find == '' then
         return
      end
      vim.ui.input({ prompt = 'Replace ' .. find .. ' with: ' }, function(replace)
         if not replace then
            return
         end
         local matches = vim.fn.systemlist({ 'rg', '--vimgrep', '--fixed-strings', '--', find })
         if #matches == 0 then
            return vim.notify('cmdkeys: no matches for ' .. find)
         end
         vim.fn.setqflist({}, ' ', {
            title = 'Replace ' .. find,
            lines = matches,
            efm = '%f:%l:%c:%m',
         })
         -- \V\C matches the text literally and case-sensitively, like rg -F.
         local pattern = '\\V\\C' .. vim.fn.escape(find, '/\\')
         local replacement = vim.fn.escape(replace, '/\\&~')
         -- The e flag keeps a file with no remaining matches from aborting the run.
         vim.cmd('cfdo %s/' .. pattern .. '/' .. replacement .. '/gce | update')
      end)
   end)
end

function M.setup()
   -- File
   map({ 'n', 'i', 'x' }, '<D-s>', '<Cmd>update<CR>', 'Save')
   map({ 'n', 'i', 'x' }, '<D-M-s>', '<Cmd>wall<CR>', 'Save all')
   map('n', '<D-o>', file_picker, 'Open file')
   map('n', '<D-O>', symbol_picker, 'Go to symbol')

   -- Edit
   map('x', '<D-x>', '"+d', 'Cut to clipboard')
   map('n', '<D-K>', '"_dd', 'Delete line')
   map('i', '<D-K>', '<C-o>"_dd', 'Delete line')
   map('x', '<D-K>', '"_D', 'Delete lines')
   map({ 'n', 'x' }, '<D-L>', highlight_occurrences, 'Highlight all occurrences')
   map('n', '<D-H>', replace_in_files, 'Replace in files')

   -- Navigate
   map('n', '<D-l>', go_to_line, 'Go to line')
   map('n', '<D-i>', vim.lsp.buf.hover, 'Show info')
   map('n', '<D-M>', diagnostics, 'Diagnostics')

   -- View
   map('n', '<D-b>', toggle_explorer, 'Toggle file explorer')
   map('n', '<D-E>', explorer_picker, 'Explorer picker')
   map('n', '<D-\\>', '<Cmd>vsplit<CR>', 'Split right')

   -- Both terminals send Ctrl-A, Ctrl-E, and Ctrl-U for Cmd-Left, Cmd-Right,
   -- and Cmd-Backspace. Ctrl-U already deletes to the start of the line.
   map('i', '<C-a>', '<C-o>^', 'Start of line')
   map('i', '<C-e>', '<End>', 'End of line')
end

return M
