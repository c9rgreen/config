-- frontmatter -- fold the metadata block at the top of a markdown file, and
-- start with it closed. Treesitter's markdown folds leave the block out.
--
-- Its lines are found by reading the text instead of the syntax tree, which is
-- parsed in the background: the fold has to be there to close when the file
-- opens.

local M = {}

local cache = {} -- buf -> { tick, last }

vim.api.nvim_create_autocmd('BufWipeout', {
   group = vim.api.nvim_create_augroup('config_frontmatter', { clear = true }),
   callback = function(ev)
      cache[ev.buf] = nil
   end,
})

-- The last line of the block (YAML between --- lines, or TOML between +++
-- lines), or 0 without one.
local function last_line(buf)
   local tick = vim.api.nvim_buf_get_changedtick(buf)
   local c = cache[buf]
   if c and c.tick == tick then
      return c.last
   end
   local last = 0
   local lines = vim.api.nvim_buf_get_lines(buf, 0, 1, false)
   local fence = (lines[1] or ''):match('^(%-%-%-)%s*$') or (lines[1] or ''):match('^(%+%+%+)%s*$')
   if fence then
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      for i = 2, #lines do
         if vim.startswith(lines[i], fence) and lines[i]:match('^...%s*$') then
            last = i
            break
         end
      end
   end
   cache[buf] = { tick = tick, last = last }
   return last
end

-- 'foldexpr' for markdown: the block is one fold, the rest is Treesitter's.
function M.foldexpr()
   if vim.v.lnum <= last_line(vim.api.nvim_get_current_buf()) then
      return vim.v.lnum == 1 and '>1' or '1'
   end
   return vim.treesitter.foldexpr()
end

-- Close the block's fold in a window.
function M.close(win)
   if last_line(vim.api.nvim_win_get_buf(win)) > 0 then
      vim.api.nvim_win_call(win, function()
         vim.cmd('silent! 1foldclose')
      end)
   end
end

return M
