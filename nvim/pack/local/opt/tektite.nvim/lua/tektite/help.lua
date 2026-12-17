-- tektite.help — a floating cheat sheet of the keys for the focused pane.

local config = require('tektite.config')

local M = {}

local pane_keys = {
   explorer = {
      { '<CR> o l', 'Open note / toggle folder' },
      { 'h', 'Collapse folder' },
      { '<Space>', 'Fold folder' },
      { 'H / L', 'Collapse / expand all' },
      { '/', 'Filter by name (<Esc> clears)' },
      { 's / click header', 'Cycle sort: modified, created, name' },
      { 'right-click', 'Menu: open, rename, copy, new …' },
      { 'middle-click', 'Open in vertical split' },
      { 'a / A', 'New note / folder here' },
      { 'r', 'Rename (updates links)' },
      { 'd', 'Delete to trash' },
      { 'y / Y', 'Copy path / wikilink' },
      { 'O', 'Open with system app' },
      { '<C-v> <C-x> <C-t>', 'Open in vsplit / split / tab' },
      { '<Tab> <S-Tab>', 'Next / previous pane' },
      { 'R', 'Reload vault' },
      { 'q', 'Close explorer' },
   },
   panel = {
      { '<CR> o', 'Jump to heading / open note / expand tag' },
      { 'click / right-click', 'Expand tag / menu' },
      { 'middle-click', 'Open note in vertical split' },
      { '> <', 'Next / previous view' },
      { '1-4', 'Outline, Backlinks, Tags, Links' },
      { '<C-v> <C-x>', 'Open in vsplit / split' },
      { '<Tab> <S-Tab>', 'Next / previous pane' },
      { 'q', 'Close panel' },
   },
   graph = {
      { 'h j k l', 'Pan' },
      { '+ - / wheel', 'Zoom' },
      { 'drag', 'Pan' },
      { 'right-click', 'Menu: open, local graph, toggles' },
      { 'f', 'Fit to window' },
      { '<Tab> <S-Tab>', 'Next / previous node' },
      { 'arrows', 'Nearest node in that direction' },
      { 'c', 'Centre on selection' },
      { '<CR> o / double-click', 'Open selected' },
      { 'L', 'Toggle labels' },
      { 'u', 'Toggle unresolved links' },
      { 't', 'Toggle tags' },
      { 'r', 'Rebuild layout' },
      { 'g', 'Switch global / local graph' },
      { '[ ]', 'Local graph depth' },
      { 'q <Esc>', 'Back to the note' },
   },
   note = {
      { '<CR> gf', 'Follow link / footnote / tag / URL' },
      { 'K', 'Preview footnote' },
      { 'click (reading)', 'Follow link / toggle task' },
      { '<C-LeftMouse>', 'Follow link' },
      { 'middle-click', 'Open link in vertical split' },
      { 'right-click', 'Link menu' },
      { 'i a o …', 'Start editing (from reading)' },
      { '[[', 'Link completion (# for headings)' },
      { '<CR> (insert)', 'Continue list, task, quote' },
      { '<Tab> <S-Tab> (insert)', 'Nest / unnest list item' },
      { '<C-b> <C-i> <C-k> (visual)', 'Bold, italic, link' },
   },
}

local function leader_display(lhs)
   local leader = vim.g.mapleader or '\\'
   return (lhs:gsub('<leader>', leader == ' ' and '<Space>' or leader))
end

function M.lines(pane)
   local actions = require('tektite.actions')
   local out, hls = {}, {}
   local function section(title)
      if #out > 0 then
         out[#out + 1] = ''
      end
      out[#out + 1] = title
      hls[#hls + 1] = { #out - 1, 'Title' }
   end
   local function row(k, d)
      out[#out + 1] = string.format('  %-26s %s', k, d)
      hls[#hls + 1] = { #out - 1, 'Special', 2, 2 + #k }
   end
   if pane and pane_keys[pane] then
      section(({ explorer = 'Explorer', panel = 'Side panel', graph = 'Graph' })[pane] or pane)
      for _, r in ipairs(pane_keys[pane]) do
         row(r[1], r[2])
      end
   end
   local function scope(title, name)
      local entries = {}
      for lhs, a in pairs(config.keys(name)) do
         if actions.list[a] then
            entries[#entries + 1] = { leader_display(lhs), actions.list[a].desc }
         end
      end
      table.sort(entries, function(x, y) return x[2] < y[2] end)
      section(title)
      for _, e in ipairs(entries) do
         row(e[1], e[2])
      end
   end
   if not pane or pane == 'note' then
      section('Notes')
      for _, r in ipairs(pane_keys.note) do
         row(r[1], r[2])
      end
      scope('Note commands', 'note')
      scope('Insert mode', 'insert')
   end
   scope('Everywhere in the workspace', 'global')
   return out, hls
end

function M.show(pane)
   if not pane then
      local ft = vim.bo.filetype
      pane = ({ tektiteexplorer = 'explorer', tektitepanel = 'panel', tektitegraph = 'graph' })[ft]
   end
   local lines, hls = M.lines(pane)
   local width = 0
   for _, l in ipairs(lines) do
      width = math.max(width, vim.api.nvim_strwidth(l))
   end
   width = math.min(width + 2, vim.o.columns - 4)
   local height = math.min(#lines, vim.o.lines - 6)
   local buf = vim.api.nvim_create_buf(false, true)
   vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
   vim.bo[buf].modifiable = false
   vim.bo[buf].bufhidden = 'wipe'
   local ns = vim.api.nvim_create_namespace('tektite.help')
   for _, h in ipairs(hls) do
      if h[3] then
         vim.api.nvim_buf_set_extmark(buf, ns, h[1], h[3], { end_col = h[4], hl_group = h[2] })
      else
         vim.api.nvim_buf_set_extmark(buf, ns, h[1], 0, { end_col = #lines[h[1] + 1], hl_group = h[2] })
      end
   end
   local win = vim.api.nvim_open_win(buf, true, {
      relative = 'editor',
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2) - 1,
      col = math.floor((vim.o.columns - width) / 2),
      style = 'minimal',
      border = 'rounded',
      title = ' tektite · keys ',
      title_pos = 'center',
      zindex = 70,
   })
   for _, k in ipairs({ 'q', '<Esc>', '?' }) do
      vim.keymap.set('n', k, function()
         if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
         end
      end, { buffer = buf, nowait = true })
   end
   vim.api.nvim_create_autocmd('WinLeave', {
      buffer = buf,
      once = true,
      callback = function()
         if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
         end
      end,
   })
end

return M
