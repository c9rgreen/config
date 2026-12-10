-- tektite.actions — every command in one table: name -> { desc, fn }.
-- Key bindings, the command palette and :Tektite <action> all use it.

local util = require('tektite.util')
local config = require('tektite.config')
local picker = require('tektite.picker')
local icons = require('tektite.icons')

local M = {}

local insert_text

local function ws_mod()
   return require('tektite.workspace')
end

-- The workspace for the current tab, opening one when there is none.
local function ws()
   local w = ws_mod().current()
   if w then
      return w
   end
   local root = require('tektite.vault').locate(nil)
   return ws_mod().open(root)
end
M.ws = ws

----------------------------------------------------------------------------
-- Pickers
----------------------------------------------------------------------------

function M.open_switcher()
   local w = ws()
   local vault = w.vault
   local items = {}
   local recent = {}
   for _, f in ipairs(vault:notes()) do
      recent[#recent + 1] = f
   end
   table.sort(recent, function(a, b) return a.mtime > b.mtime end)
   for _, f in ipairs(recent) do
      local name = util.stem(f.rel)
      local folder = util.dirname_rel(f.rel)
      local text = name .. (folder ~= '' and ('  ' .. folder) or '')
      items[#items + 1] = { text = text, rel = f.rel, name = name, icon = icons.item_file(f.rel), hl = { { #name, #text, 'Comment' } } }
      for _, a in ipairs(f.note and f.note.aliases or {}) do
         local t = a .. '  → ' .. name
         items[#items + 1] = { text = t, rel = f.rel, name = a, icon = icons.item_file(f.rel), hl = { { #a, #t, 'Comment' } } }
      end
   end
   if config.options.explorer.show_attachments then
      for rel, f in pairs(vault.files) do
         if f.ext ~= 'md' then
            local text = util.basename(rel)
            local folder = util.dirname_rel(rel)
            text = text .. (folder ~= '' and ('  ' .. folder) or '')
            items[#items + 1] = { text = text, rel = rel, name = util.basename(rel), icon = icons.item_file(rel), hl = { { 0, #text, 'TektiteAttachment' } } }
         end
      end
   end
   picker.open({
      title = 'Open note · ' .. vault.name,
      items = items,
      create_label = 'Create note',
      on_select = function(item, _, how)
         local f = vault.files[item.rel]
         if f and require('tektite.explorer').external[f.ext] then
            vim.ui.open(f.path)
         else
            w:open_note(item.rel, { how = how })
         end
      end,
      on_create = function(query)
         local rel = vault:create_note(query, { from = w:current_rel() })
         if rel then
            w:open_note(rel)
         end
      end,
   })
end

-- Search the contents of every note. Plain text, smart case: lower case
-- matches any case, a capital makes it exact.
function M.open_search(query)
   local w = ws()
   local vault = w.vault
   local items
   if vim.fn.executable('rg') == 1 then
      items = picker.process_source(function(q)
         local cmd = { 'rg', '--vimgrep', '--smart-case', '--fixed-strings', '--max-columns', '300', '--glob', '*.md' }
         for _, n in ipairs(config.options.ignore) do
            cmd[#cmd + 1] = '--glob'
            cmd[#cmd + 1] = '!' .. n .. '/'
         end
         cmd[#cmd + 1] = '--'
         cmd[#cmd + 1] = q
         cmd[#cmd + 1] = '.'
         return cmd
      end, function(line)
         local file, lnum, col, text = line:match('^%.?/?(.-):(%d+):(%d+):(.*)$')
         if not file then
            return nil
         end
         if vault:ignored(file) then
            return nil
         end
         local name = util.stem(file)
         text = vim.trim(text)
         local display = name .. ':' .. lnum .. '  ' .. text
         return {
            text = display,
            icon = icons.item_file(file),
            rel = file,
            lnum = tonumber(lnum),
            col = tonumber(col),
            hl = { { 0, #name, 'TektiteLink' }, { #name, #name + 1 + #lnum, 'Comment' } },
         }
      end, { cwd = vault.root })
   else
      items = function(q, done)
         if q == '' then
            return done({})
         end
         local out = {}
         for _, f in ipairs(vault:notes()) do
            local text = util.read(f.path) or ''
            local lnum = 0
            for line in (text .. '\n'):gmatch('(.-)\r?\n') do
               lnum = lnum + 1
               if picker.smartcase_find(line, q) then
                  local name = util.stem(f.rel)
                  local display = name .. ':' .. lnum .. '  ' .. vim.trim(line)
                  out[#out + 1] = { text = display, rel = f.rel, lnum = lnum, icon = icons.item_file(f.rel), hl = { { 0, #name, 'TektiteLink' } } }
               end
            end
         end
         done(out)
      end
   end
   picker.open({
      title = 'Search ' .. vault.name,
      items = items,
      query = query,
      on_select = function(item, _, how)
         w:open_note(item.rel, { lnum = item.lnum, how = how })
         if item.col then
            pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, item.col - 1 })
         end
      end,
   })
end

-- Find in this note: matching lines, live. <C-f> again searches the vault.
function M.find_in_note()
   ws()
   local buf = vim.api.nvim_get_current_buf()
   local win = vim.api.nvim_get_current_win()
   local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   local items = {}
   for i, l in ipairs(lines) do
      if vim.trim(l) ~= '' then
         local prefix = string.format('%4d  ', i)
         items[#items + 1] = { text = prefix .. l, lnum = i, hl = { { 0, #prefix, 'LineNr' } } }
      end
   end
   picker.open({
      title = 'Find in note  (<C-f> search all notes)',
      items = items,
      fuzzy = false,
      on_select = function(item)
         if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_set_current_win(win)
         end
         vim.cmd("normal! m'")
         pcall(vim.api.nvim_win_set_cursor, 0, { item.lnum, 0 })
         vim.cmd('normal! zv')
      end,
      keys = {
         ['<C-f>'] = function(query) M.open_search(query) end,
      },
   })
end

function M.search_tag(tag)
   local w = ws()
   local d = w.vault:derived()
   local items = {}
   for t, entry in pairs(d.tags) do
      if t == tag or vim.startswith(t, tag .. '/') then
         for rel in pairs(entry.notes) do
            local name = util.stem(rel)
            items[#items + 1] = { text = name .. '  #' .. t, rel = rel, icon = icons.item_file(rel), hl = { { #name, #name + 3 + #t, 'TektiteTag' } } }
         end
      end
   end
   table.sort(items, function(a, b) return a.text:lower() < b.text:lower() end)
   picker.open({
      title = 'Notes tagged #' .. tag,
      items = items,
      on_select = function(item, _, how)
         local note = w.vault:note(item.rel)
         local lnum
         for _, t in ipairs(note and note.tags or {}) do
            if t.tag == tag then
               lnum = t.lnum
               break
            end
         end
         w:open_note(item.rel, { lnum = lnum, how = how })
      end,
   })
end

function M.open_theme_picker()
   local original = vim.g.colors_name
   local items = {}
   for _, name in ipairs(vim.fn.getcompletion('', 'color')) do
      items[#items + 1] = { text = name, name = name }
   end
   local function apply(name)
      pcall(vim.cmd.colorscheme, name)
   end
   picker.open({
      title = 'Change theme',
      items = items,
      on_move = function(item) apply(item.name) end,
      on_select = function(item) apply(item.name) end,
      on_cancel = function()
         if original then
            apply(original)
         end
      end,
   })
end

function M.open_vaults()
   local items = {}
   for _, v in ipairs(require('tektite.vault').known()) do
      local text = v.name .. '  ' .. vim.fn.fnamemodify(v.path, ':~')
      items[#items + 1] = { text = text, path = v.path, name = v.name, icon = icons.item_dir(v.path), hl = { { #v.name, #text, 'Comment' } } }
   end
   if #items == 0 then
      util.notify('Obsidian has no vaults registered. Open one with :Tektite <folder>.')
      return
   end
   picker.open({
      title = 'Open vault',
      items = items,
      on_select = function(item) ws_mod().open(item.path) end,
   })
end

-- The palette's picker: mini.pick when it is set up (palette.picker =
-- 'auto' or 'mini'), else tektite's own.
local function use_mini_pick()
   local want = config.options.palette.picker
   if want == 'builtin' then
      return false
   end
   if _G.MiniPick then
      return true
   end
   if want == 'mini' then
      util.warn("palette.picker = 'mini' but mini.pick is not set up; using the built-in picker")
   end
   return false
end

-- Today's date or the time now, in the configured format (see
-- editing.date_format), like Obsidian's "Insert current date/time".
function M.date_text(kind)
   local opts = config.options.editing
   local w = ws_mod().current()
   local tpl = w and w.vault.templates_settings or {}
   local fmt
   if kind == 'time' then
      fmt = opts.time_format or tpl.timeFormat
      fmt = (fmt and fmt ~= '') and fmt or 'HH:mm'
   else
      fmt = opts.date_format or tpl.dateFormat
      fmt = (fmt and fmt ~= '') and fmt or 'YYYY-MM-DD'
   end
   return require('tektite.daily').format(fmt)
end

-- Insert text after the cursor from Normal mode (a reading-mode note
-- switches to editing first) and leave the cursor on its last character.
insert_text = function(text)
   local buf = vim.api.nvim_get_current_buf()
   if not vim.bo[buf].modifiable then
      if vim.b[buf].tektite_mode == 'reading' then
         require('tektite.note').set_mode(buf, 'editing')
      else
         return util.warn('Buffer is not modifiable')
      end
   end
   local empty = vim.api.nvim_get_current_line() == ''
   vim.api.nvim_put({ text }, 'c', not empty, false)
end

function M.open_palette()
   local items = {}
   for _, name in ipairs(M.order) do
      local a = M.list[name]
      if a.palette ~= false then
         local keys = M.keys_for(name)
         local text = a.desc .. (keys ~= '' and ('  ' .. keys) or '')
         items[#items + 1] = { text = text, action = name, desc_len = #a.desc, hl = { { #a.desc, #text, 'Comment' } } }
      end
   end
   local origin = vim.api.nvim_get_current_win()
   local function run(item)
      if vim.api.nvim_win_is_valid(origin) then
         vim.api.nvim_set_current_win(origin)
      end
      M.run(item.action)
   end
   if use_mini_pick() then
      local ns = vim.api.nvim_create_namespace('tektite.palette')
      MiniPick.start({
         source = {
            name = 'Tektite',
            items = items,
            show = function(buf, shown, query)
               MiniPick.default_show(buf, shown, query)
               vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
               for i, item in ipairs(shown) do
                  if type(item) == 'table' and #item.text > item.desc_len then
                     pcall(vim.api.nvim_buf_set_extmark, buf, ns, i - 1, item.desc_len, {
                        end_col = #item.text, hl_group = 'Comment', priority = 150,
                     })
                  end
               end
            end,
            -- Run after the picker has closed, back in the note window.
            choose = function(item)
               vim.schedule(function() run(item) end)
            end,
         },
      })
      return
   end
   picker.open({
      title = 'Command palette',
      items = items,
      on_select = run,
   })
end

function M.insert_link()
   local w = ws()
   local win = vim.api.nvim_get_current_win()
   local items = {}
   for _, f in ipairs(w.vault:notes()) do
      local name = util.stem(f.rel)
      local folder = util.dirname_rel(f.rel)
      local text = name .. (folder ~= '' and ('  ' .. folder) or '')
      items[#items + 1] = { text = text, rel = f.rel, name = name, icon = icons.item_file(f.rel), hl = { { #name, #text, 'Comment' } } }
   end
   local function insert(link)
      vim.api.nvim_set_current_win(win)
      local buf = vim.api.nvim_get_current_buf()
      if vim.b[buf].tektite_mode == 'reading' then
         require('tektite.note').set_mode(buf, 'editing')
      end
      local row, col = unpack(vim.api.nvim_win_get_cursor(0))
      local line = vim.api.nvim_get_current_line()
      local at = math.min(col + 1, #line)
      vim.api.nvim_buf_set_text(buf, row - 1, at, row - 1, at, { link })
      vim.api.nvim_win_set_cursor(0, { row, at + #link - 1 })
   end
   picker.open({
      title = 'Insert link',
      items = items,
      create_label = 'Link to new note',
      on_select = function(item) insert('[[' .. w.vault:link_text(item.rel) .. ']]') end,
      on_create = function(query) insert('[[' .. query .. ']]') end,
   })
end

----------------------------------------------------------------------------
-- The action table
----------------------------------------------------------------------------

local function main_buf()
   local w = ws()
   return vim.api.nvim_win_get_buf(w:main_win()), w
end

M.list = {
   open_switcher = { desc = 'Quick switcher: open note', fn = M.open_switcher },
   open_search = { desc = 'Search all notes', fn = function() M.open_search() end },
   find_in_note = { desc = 'Find in this note', fn = M.find_in_note },
   open_palette = { desc = 'Command palette', fn = M.open_palette, palette = false },
   new_note = {
      desc = 'New note',
      fn = function()
         local w = ws()
         vim.ui.input({ prompt = 'New note: ', default = 'Untitled' }, function(name)
            if not name or vim.trim(name) == '' then
               return
            end
            local rel = w.vault:create_note(vim.trim(name), { from = w:current_rel(), unique = true })
            if rel then
               w:open_note(rel)
               local buf = vim.api.nvim_get_current_buf()
               require('tektite.note').set_mode(buf, 'editing')
            end
         end)
      end,
   },
   daily_note = {
      desc = "Today's daily note",
      fn = function(offset)
         local w = ws()
         local rel = require('tektite.daily').ensure(w.vault, tonumber(offset) or 0)
         if rel then
            w:open_note(rel)
         end
      end,
   },
   save = {
      desc = 'Save note',
      fn = function()
         local buf = main_buf()
         vim.api.nvim_buf_call(buf, function() vim.cmd('silent update') end)
      end,
   },
   toggle_mode = {
      desc = 'Toggle reading / editing',
      fn = function() require('tektite.note').toggle_mode(main_buf()) end,
   },
   follow_link = {
      desc = 'Follow link under cursor',
      palette = false,
      fn = function()
         if not require('tektite.note').follow() then
            local lhs = M.last_lhs or '<CR>'
            vim.api.nvim_feedkeys(vim.keycode(lhs), 'ni', false)
         end
      end,
   },
   close_tab = { desc = 'Close tab', fn = function() require('tektite.tabs').close(ws()) end },
   reopen_closed_tab = { desc = 'Reopen closed tab', fn = function() require('tektite.tabs').reopen(ws()) end },
   next_tab = { desc = 'Next tab', fn = function() require('tektite.tabs').step(ws(), 1) end },
   previous_tab = { desc = 'Previous tab', fn = function() require('tektite.tabs').step(ws(), -1) end },
   rename_note = { desc = 'Rename note (updates links)', fn = function() require('tektite.ops').rename_prompt(ws()) end },
   delete_note = { desc = 'Delete note', fn = function() require('tektite.ops').delete(ws()) end },
   open_theme_picker = { desc = 'Change theme', fn = M.open_theme_picker },
   cycle_side_panel = { desc = 'Cycle side panel', fn = function() require('tektite.panel').cycle(ws(), 1) end },
   show_outline = { desc = 'Show outline', fn = function() require('tektite.panel').show(ws(), 'outline') end },
   show_backlinks = { desc = 'Show backlinks', fn = function() require('tektite.panel').show(ws(), 'backlinks') end },
   show_tags = { desc = 'Show tags', fn = function() require('tektite.panel').show(ws(), 'tags') end },
   show_links = { desc = 'Show outgoing links', fn = function() require('tektite.panel').show(ws(), 'links') end },
   focus_explorer = {
      desc = 'Focus file explorer',
      fn = function()
         local w = ws()
         if vim.api.nvim_get_current_win() == w.explorer then
            vim.api.nvim_set_current_win(w:main_win())
         else
            w:open_explorer(true)
         end
      end,
   },
   focus_panel = {
      desc = 'Focus side panel',
      fn = function()
         local w = ws()
         if vim.api.nvim_get_current_win() == w.panel then
            vim.api.nvim_set_current_win(w:main_win())
         else
            w:open_panel(true)
         end
      end,
   },
   toggle_left_sidebar = { desc = 'Toggle left sidebar', fn = function() ws():toggle_left() end },
   toggle_right_sidebar = { desc = 'Toggle right sidebar', fn = function() ws():toggle_right() end },
   toggle_focus_mode = { desc = 'Toggle focus mode', fn = function() ws():toggle_focus() end },
   open_graph = { desc = 'Graph view', fn = function() require('tektite.graph').open(ws()) end },
   open_local_graph = {
      desc = 'Local graph of this note',
      fn = function()
         local w = ws()
         local rel = w:current_rel()
         local graph_state = vim.b[vim.api.nvim_win_get_buf(w:main_win())].tektite_graph
         if graph_state and graph_state.prev_buf and vim.api.nvim_buf_is_valid(graph_state.prev_buf) then
            rel = w.vault:rel(vim.api.nvim_buf_get_name(graph_state.prev_buf))
         end
         if not rel or not w.vault.files[rel] then
            util.warn('Open a note first')
            return
         end
         require('tektite.graph').open(w, rel)
      end,
   },
   refresh = {
      desc = 'Reload vault from disk',
      fn = function()
         local w = ws()
         w.vault:refresh(function() util.notify('Reloaded ' .. w.vault.name) end)
         vim.cmd('silent! checktime')
      end,
   },
   back = { desc = 'Back', palette = false, fn = function() vim.cmd('execute "normal! \\<C-o>"') end },
   forward = { desc = 'Forward', palette = false, fn = function() vim.cmd('execute "normal! \\<C-i>"') end },
   toggle_task = { desc = 'Toggle task checkbox', fn = function() require('tektite.note').toggle_task() end },
   preview_footnote = {
      desc = 'Preview footnote under cursor',
      palette = false,
      fn = function()
         if not require('tektite.note').preview_footnote() then
            -- Off a footnote, the key keeps its usual meaning.
            vim.api.nvim_feedkeys(vim.keycode(M.last_lhs or 'K'), 'ni', false)
         end
      end,
   },
   insert_link = { desc = 'Insert link to note', fn = M.insert_link },
   insert_date = { desc = 'Insert current date', fn = function() insert_text(M.date_text('date')) end, text = function() return M.date_text('date') end },
   insert_time = { desc = 'Insert current time', fn = function() insert_text(M.date_text('time')) end, text = function() return M.date_text('time') end },
   open_in_obsidian = { desc = 'Open this note in Obsidian', fn = function() require('tektite.ops').open_in_obsidian(ws()) end },
   copy_uri = {
      desc = 'Copy obsidian:// link to this note',
      fn = function()
         local w = ws()
         local uri = require('tektite.ops').uri(w.vault, w:current_rel())
         vim.fn.setreg('+', uri)
         vim.fn.setreg('"', uri)
         util.notify('Copied ' .. uri)
      end,
   },
   toggle_hints = {
      desc = 'Toggle shortcut hints',
      fn = function()
         config.options.hints = not config.options.hints
         vim.cmd('redrawstatus!')
      end,
   },
   open_vaults = { desc = 'Open another vault', fn = M.open_vaults },
   help = { desc = 'Keyboard shortcuts', fn = function() require('tektite.help').show() end },
}

M.order = {
   'open_switcher', 'open_search', 'find_in_note', 'new_note', 'daily_note', 'save',
   'toggle_mode', 'insert_link', 'insert_date', 'insert_time', 'toggle_task', 'rename_note', 'delete_note',
   'open_graph', 'open_local_graph', 'cycle_side_panel', 'show_outline', 'show_backlinks',
   'show_tags', 'show_links', 'focus_explorer', 'focus_panel', 'toggle_left_sidebar',
   'toggle_right_sidebar', 'toggle_focus_mode', 'close_tab', 'reopen_closed_tab', 'next_tab',
   'previous_tab', 'open_theme_picker', 'toggle_hints', 'open_in_obsidian', 'copy_uri',
   'open_vaults', 'refresh', 'help', 'open_palette', 'follow_link', 'back', 'forward',
}

function M.run(name, ...)
   local a = M.list[name]
   if not a then
      util.warn('Unknown action: ' .. tostring(name))
      return
   end
   return a.fn(...)
end

-- The bound keys for an action, for display.
function M.keys_for(name)
   local out = {}
   for _, scope in ipairs({ 'global', 'note', 'insert' }) do
      for lhs, action in pairs(config.keys(scope)) do
         if action == name then
            out[#out + 1] = lhs:gsub('<leader>', vim.g.mapleader == ' ' and '␣' or (vim.g.mapleader or '\\'))
         end
      end
   end
   table.sort(out, function(a, b) return #a < #b end)
   return table.concat(out, ' ')
end

-- Bind a key scope ('global', 'note' or 'insert') in a buffer.
function M.map_scope(buf, scope)
   for lhs, name in pairs(config.keys(scope)) do
      local a = M.list[name]
      if a and scope == 'insert' then
         if a.text then
            -- Typed as text: no key codes, no remapping.
            vim.keymap.set('i', lhs, a.text, { buffer = buf, desc = a.desc, expr = true, replace_keycodes = false })
         else
            util.warn(string.format('keys.insert: action %q cannot run in Insert mode', name))
         end
      elseif a then
         vim.keymap.set('n', lhs, function()
            M.last_lhs = lhs
            M.run(name)
         end, { buffer = buf, desc = a.desc, nowait = scope == 'note' and lhs == '<CR>' })
      else
         util.warn(string.format('keys.%s: unknown action %q for %s', scope, tostring(name), lhs))
      end
   end
end

return M
