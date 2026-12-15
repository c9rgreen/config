-- tektite.render — decorations for note buffers, drawn with extmarks:
--   * wikilinks show their alias or name, unresolved ones dimmed
--   * mini.icons glyphs before links (render.link_icons)
--   * tags, bullets (•), headings marked with § (render.heading)
--   * tasks: an icon per state ([ ] [x] [/] [-] [>] [<] [!] [?] [*]),
--     Nerd Font glyphs with mini.icons, else Unicode (render.tasks)
--   * callouts (> [!note] Title) with an icon and the callout's colour
--   * ==highlights==, footnotes ([^1] as ¹ in reading mode), and a label
--     and colour for ```mermaid blocks
--   * %%comments%%: dimmed while editing, hidden in reading mode
--   * Excalidraw drawing files in reading mode: only a label, with the
--     drawn preview (from glimpse) below it
--   * in reading mode: $math$ as Unicode and --- as a full-width rule
-- Concealed syntax comes back on the cursor line while editing
-- (concealcursor is empty in editing mode).

local config = require('tektite.config')
local parse = require('tektite.parse')
local util = require('tektite.util')

local M = {}

local ns = vim.api.nvim_create_namespace('tektite.render')

local callouts = {
   note = { '✎', 'Note' }, info = { 'ℹ', 'Note' }, todo = { '☐', 'Note' },
   abstract = { '≡', 'Note' }, summary = { '≡', 'Note' }, tldr = { '≡', 'Note' },
   tip = { '✦', 'Tip' }, hint = { '✦', 'Tip' }, important = { '✦', 'Tip' },
   success = { '✓', 'Ok' }, check = { '✓', 'Ok' }, done = { '✓', 'Ok' },
   question = { '?', 'Warn' }, help = { '?', 'Warn' }, faq = { '?', 'Warn' },
   warning = { '⚠', 'Warn' }, caution = { '⚠', 'Warn' }, attention = { '⚠', 'Warn' },
   failure = { '✗', 'Error' }, fail = { '✗', 'Error' }, missing = { '✗', 'Error' },
   danger = { '⚡', 'Error' }, error = { '⚡', 'Error' }, bug = { '🐞', 'Error' },
   example = { '▤', 'Tip' }, quote = { '❝', 'Quote' }, cite = { '❝', 'Quote' },
}

-- Task states: box character -> { symbol, highlight, struck through }.
local task_sets = {
   nerd = {
      [' '] = { '\u{f0131}', 'TektiteTaskOpen' }, -- md-checkbox_blank_outline
      x = { '\u{f0c52}', 'TektiteTaskDone', true }, -- md-checkbox_outline
      ['/'] = { '\u{f0856}', 'TektiteTaskProgress' }, -- md-checkbox_intermediate
      ['-'] = { '\u{f0158}', 'TektiteTaskCancelled', true }, -- md-close_box_outline
      ['>'] = { '\u{f06c2}', 'TektiteTaskForward' }, -- md-arrow_right_box
      ['<'] = { '\u{f00f0}', 'TektiteTaskForward' }, -- md-calendar_clock
      ['!'] = { '\u{f0027}', 'TektiteTaskImportant' }, -- md-alert_box
      ['?'] = { '\u{f078b}', 'TektiteTaskQuestion' }, -- md-help_box
      ['*'] = { '\u{f0a74}', 'TektiteTaskStar' }, -- md-star_box_outline
   },
   unicode = {
      [' '] = { '☐', 'TektiteTaskOpen' },
      x = { '☑', 'TektiteTaskDone', true },
      ['/'] = { '◐', 'TektiteTaskProgress' },
      ['-'] = { '☒', 'TektiteTaskCancelled', true },
      ['>'] = { '➜', 'TektiteTaskForward' },
      ['<'] = { '◷', 'TektiteTaskForward' },
      ['!'] = { '!', 'TektiteTaskImportant' },
      ['?'] = { '?', 'TektiteTaskQuestion' },
      ['*'] = { '★', 'TektiteTaskStar' },
   },
}

-- The task state for a box character, from render.tasks: 'auto' (Nerd Font
-- glyphs when mini.icons is set up with glyphs, else Unicode), 'nerd',
-- 'unicode', or a table of overrides { [box] = { symbol, hl } }.
local function task_state(box)
   local opt = config.options.render.tasks
   local set
   if opt == 'nerd' or opt == 'unicode' then
      set = task_sets[opt]
   else
      set = require('tektite.icons').nerd() and task_sets.nerd or task_sets.unicode
   end
   local custom = type(opt) == 'table' and opt[box]
   if custom then
      return { custom[1], custom[2] or 'TektiteTaskOpen', custom[3] }
   end
   -- Obsidian counts any other character as checked.
   return set[box] or set[box:lower()] or set.x
end

local function mark(buf, row, col, opts)
   pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

-- A mini.icons glyph before a link to another file, from what it resolves
-- to (or, for a missing note, from the name it would get).
local function link_icon(buf, row, col, target, resolved_rel)
   if target == '' or not config.options.render.link_icons then
      return
   end
   local icons = require('tektite.icons')
   if not icons.enabled() then
      return
   end
   local name = resolved_rel or target
   if not resolved_rel and not name:match('%.%w+$') then
      name = name .. '.md'
   end
   local glyph, hl = icons.file(name)
   if glyph then
      mark(buf, row, col, {
         virt_text = { { glyph .. ' ', resolved_rel and hl or 'TektiteLinkUnresolved' } },
         virt_text_pos = 'inline',
      })
   end
end

local function render_links(buf, vault, from_rel, row, line)
   for _, l in ipairs(parse.line_links(line)) do
      if l.kind == 'wiki' then
         local rel = l.target ~= '' and vault:resolve(l.target, from_rel) or nil
         local resolved = l.target == '' or rel ~= nil
         local hl = resolved and 'TektiteLink' or 'TektiteLinkUnresolved'
         local s0 = l.s - 1 -- 0-based start of '!' or '[['
         link_icon(buf, row, s0, l.target, rel)
         local open_end = l.inner_s - 1 -- 0-based col after '[['
         local inner_end = l.inner_e -- 0-based col of first ']'
         mark(buf, row, s0, { end_col = open_end, conceal = '' })
         mark(buf, row, inner_end, { end_col = l.e, conceal = '' })
         if l.alias then
            -- Hide "target|", show only the alias.
            local bar = line:find('|', l.inner_s, true)
            if bar and bar <= l.inner_e then
               mark(buf, row, open_end, { end_col = bar, conceal = '' })
               mark(buf, row, bar, { end_col = inner_end, hl_group = hl })
            end
         else
            mark(buf, row, open_end, { end_col = inner_end, hl_group = hl })
            local hash = line:find('#', l.inner_s, true)
            if hash and hash <= l.inner_e then
               mark(buf, row, hash - 1, { end_col = hash, conceal = '›' })
            end
         end
      elseif l.kind == 'md' then
         local rel = vault:resolve(l.target, from_rel)
         link_icon(buf, row, l.s - 1, l.target, rel)
         if not rel and not l.embed then
            mark(buf, row, l.s - 1, { end_col = l.e, hl_group = 'TektiteLinkUnresolved', priority = 150 })
         end
      end
   end
end

-- ==highlighted text==: hide the markers, colour the text. The markers must
-- hug the text, so "a == b == c" is left alone.
local function render_highlights(buf, row, line)
   local clean = parse.strip_code(line)
   local init = 1
   while true do
      local s, e, body = clean:find('==([^=]+)==', init)
      if not s then
         break
      end
      if body:match('^%s') or body:match('%s$') then
         init = s + 2
      else
         mark(buf, row, s - 1, { end_col = s + 1, conceal = '' })
         mark(buf, row, s + 1, { end_col = e - 2, hl_group = 'TektiteHighlight' })
         mark(buf, row, e - 2, { end_col = e, conceal = '' })
         init = e + 1
      end
   end
end

-- Footnote references and definitions show their label as a superscript in
-- reading mode ([^1] as ¹, [^note] as ⁿᵒᵗᵉ, else [label]); inline footnotes
-- ^[text] and everything while editing are only coloured.
local function render_footnotes(buf, row, line, reading)
   for _, f in ipairs(parse.line_footnotes(line)) do
      if reading and not f.inline then
         local text = require('tektite.mathtext').superscript(f.label) or ('[' .. f.label .. ']')
         mark(buf, row, f.s - 1, { end_col = f.e, conceal = '' })
         mark(buf, row, f.s - 1, { virt_text = { { text, 'TektiteFootnote' } }, virt_text_pos = 'inline' })
      else
         mark(buf, row, f.s - 1, { end_col = f.e, hl_group = 'TektiteFootnote' })
      end
   end
end

-- Treesitter colours ```mermaid blocks itself when it has the parser.
local mermaid_parser
local function has_mermaid_parser()
   if mermaid_parser == nil then
      local ok, res = pcall(vim.treesitter.language.add, 'mermaid')
      mermaid_parser = ok and res == true
   end
   return mermaid_parser
end

-- A line of a fenced code block. `block` is the open fence, or nil when
-- this line opens one; returns the fence still open after the line.
-- ```mermaid blocks get a label in place of the opening fence and a bar
-- down the side in reading mode, and their own colour.
local function render_fence(buf, row, line, reading, block)
   if not block then
      local f, info = line:match('^%s*([`~][`~][`~]+)%s*([^%s`]*)')
      if not f then
         return nil
      end
      block = { char = f:sub(1, 1), len = #f, mermaid = info:lower() == 'mermaid' and config.options.render.mermaid }
      if block.mermaid then
         if reading then
            mark(buf, row, 0, { end_col = #line, conceal = '' })
            mark(buf, row, 0, { virt_text = { { '◇ Mermaid diagram', 'TektiteMermaid' } }, virt_text_pos = 'inline' })
         else
            mark(buf, row, 0, { virt_text = { { ' ◇ diagram source', 'TektiteMermaid' } }, virt_text_pos = 'eol' })
         end
      end
      return block
   end
   local f = line:match('^%s*([`~][`~][`~]+)%s*$')
   if f and f:sub(1, 1) == block.char and #f >= block.len then
      if block.mermaid and reading then
         -- Blank the fence but keep its line: image plugins (glimpse) hang
         -- the drawn diagram below it, and a concealed line hides that too.
         mark(buf, row, 0, { end_col = #line, conceal = '' })
      end
      return nil
   end
   if block.mermaid then
      if reading then
         mark(buf, row, 0, { virt_text = { { '│ ', 'TektiteMermaid' } }, virt_text_pos = 'inline' })
      end
      if not has_mermaid_parser() then
         mark(buf, row, 0, { end_col = #line, hl_group = 'TektiteMermaidCode', priority = 110 })
      end
   end
   return block
end

-- A line wholly inside a comment: hidden in reading mode, else dimmed.
local function render_comment_line(buf, row, line, reading)
   if reading then
      mark(buf, row, 0, { conceal_lines = '' })
   else
      mark(buf, row, 0, { end_col = #line, hl_group = 'TektiteComment' })
   end
end

-- A drawing file in reading mode: hide every line but the anchor, which
-- keeps a label and has glimpse's preview hung below it. The anchor is
-- blanked with conceal, not conceal_lines, which would hide the image too.
local function render_drawing(buf, lines)
   local anchor = require('tektite.excalidraw').anchor(lines)
   for i, line in ipairs(lines) do
      local row = i - 1
      if row == anchor then
         mark(buf, row, 0, { end_col = #line, conceal = '' })
         mark(buf, row, 0, { virt_text = { { '◇ Excalidraw drawing', 'TektiteExcalidraw' } }, virt_text_pos = 'inline' })
      else
         mark(buf, row, 0, { conceal_lines = '' })
      end
   end
   -- Keep the cursor on the one line left to see; the CursorMoved autocmd in
   -- M.attach puts it back after a click or motion lands on a hidden line.
   vim.b[buf].tektite_drawing_row = anchor
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.api.nvim_win_get_cursor(win)[1] ~= anchor + 1 then
         pcall(vim.api.nvim_win_set_cursor, win, { anchor + 1, 0 })
      end
   end
end

-- Returns the callout highlight when this line opens a callout.
local function render_line(buf, row, line, reading, width, callout)
   -- Headings: colour by level; the # marker is drawn with render.heading
   -- (§ for each #, so ## shows as §§), or hidden when that is false.
   local hashes = line:match('^(#+)%s')
   if hashes and #hashes <= 6 then
      local level = #hashes
      local hl = 'TektiteH' .. level
      local sym = config.options.render.heading
      if type(sym) == 'table' then
         sym = sym[level] or sym[#sym]
         mark(buf, row, 0, { end_col = 1, conceal = sym, hl_group = hl })
         if level > 1 then
            mark(buf, row, 1, { end_col = level, conceal = '' })
         end
      elseif type(sym) == 'string' and sym ~= '' then
         for i = 0, level - 1 do
            mark(buf, row, i, { end_col = i + 1, conceal = sym, hl_group = hl })
         end
      else
         mark(buf, row, 0, { end_col = level + 1, conceal = '' })
      end
      mark(buf, row, level + 1, { end_col = #line, hl_group = hl })
   end

   -- Tasks and bullets.
   local ind, _, box = line:match('^(%s*)([-*+]) %[(.)%]')
   if ind then
      local st = task_state(box)
      local col = #ind
      mark(buf, row, col, { end_col = col + 5, conceal = st[1], hl_group = st[2] })
      if st[3] then
         mark(buf, row, col + 5, { end_col = #line, hl_group = 'TektiteTaskDoneText', priority = 90 })
      end
   else
      ind = line:match('^(%s*)[-*+] ')
      if ind and not line:match('^%s*[-*_]%s*[-*_]%s*[-*_][-*_%s]*$') then
         mark(buf, row, #ind, { end_col = #ind + 1, conceal = '•', hl_group = 'TektiteBullet' })
      end
   end
   -- Callouts.
   local q, ctype, fold, title = line:match('^(%s*>%s*)%[!(%w+)%]([+-]?)%s*(.*)$')
   if q then
      local c = callouts[ctype:lower()] or { '✎', 'Note' }
      local hl = 'TektiteCallout' .. c[2]
      local s = #q
      local e = s + #ctype + 3 + #fold
      local label = title == '' and (ctype:sub(1, 1):upper() .. ctype:sub(2):lower()) or ''
      mark(buf, row, s, { end_col = e, conceal = '', hl_group = hl })
      mark(buf, row, s, { virt_text = { { c[1] .. (label ~= '' and (' ' .. label) or ''), hl } }, virt_text_pos = 'inline' })
      mark(buf, row, e, { end_col = #line, hl_group = hl })
      local gt = q:find('>', 1, true)
      mark(buf, row, gt - 1, { end_col = gt, conceal = '▌', hl_group = hl })
      callout = hl
   elseif callout then
      local gt = line:match('^%s*()>')
      if gt then
         mark(buf, row, gt - 1, { end_col = gt, conceal = '▌', hl_group = callout })
      else
         callout = nil
      end
   end

   if reading then
      if config.options.render.rule
         and (line:match('^%s*%-%-%-+%s*$') or line:match('^%s*%*%*%*+%s*$') or line:match('^%s*___+%s*$')) then
         mark(buf, row, 0, { virt_text = { { string.rep('─', width), 'TektiteRule' } }, virt_text_pos = 'overlay' })
      end
      if config.options.render.math then
         local mt = require('tektite.mathtext')
         local clean = parse.strip_code(line)
         local init = 1
         while true do
            local s, e, dollars, body = clean:find('(%$%$?)([^$]+)%1', init)
            if not s then
               break
            end
            -- Inline math must hug its delimiters ($x$, not "$5 and $6").
            if #dollars == 2 or (not body:match('^%s') and not body:match('%s$')) then
               mark(buf, row, s - 1, { end_col = e, conceal = '' })
               mark(buf, row, s - 1, { virt_text = { { mt.convert(body), 'TektiteMath' } }, virt_text_pos = 'inline' })
            end
            init = e + 1
         end
      end
   end
   return callout
end

function M.refresh(buf)
   if not vim.api.nvim_buf_is_valid(buf) or not vim.b[buf].tektite_root then
      return
   end
   vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
   vim.b[buf].tektite_drawing_row = nil
   if not config.options.render.enabled then
      return
   end
   local vault = require('tektite.vault').for_path(vim.api.nvim_buf_get_name(buf))
   if not vault then
      return
   end
   local from_rel = vault:rel(vim.api.nvim_buf_get_name(buf))
   local reading = vim.b[buf].tektite_mode == 'reading'
   local win = vim.fn.bufwinid(buf)
   local width = win ~= -1 and vim.api.nvim_win_get_width(win) or 80
   local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   local opts = config.options.render
   if reading and config.options.excalidraw.enabled
      and require('tektite.excalidraw').is_drawing(lines, vim.api.nvim_buf_get_name(buf))
   then
      return render_drawing(buf, lines)
   end
   local mathblock = nil
   local callout = nil
   local comment = false -- inside a %% block
   local fence = nil -- the open code fence
   parse.walk(lines, function(lnum, line, kind)
      local row = lnum - 1
      if kind ~= 'code' then
         fence = nil
      end
      if kind == 'code' and comment then
         render_comment_line(buf, row, line, reading)
         return
      elseif kind == 'code' then
         callout = nil
         fence = render_fence(buf, row, line, reading, fence)
         return
      elseif kind ~= 'text' then
         callout = nil
         return
      end
      -- Comments: the rest of the line is drawn as if they were blank.
      if opts.comments then
         local was = comment
         local spans
         spans, comment = parse.comment_spans(line, was)
         if #spans > 0 or was then
            line = parse.blank(line, spans)
            if line:match('^%s*$') then
               render_comment_line(buf, row, line, reading)
               return
            end
            for _, sp in ipairs(spans) do
               if reading then
                  mark(buf, row, sp[1] - 1, { end_col = sp[2], conceal = '' })
               else
                  mark(buf, row, sp[1] - 1, { end_col = sp[2], hl_group = 'TektiteComment' })
               end
            end
         end
      end
      -- $$ blocks spanning lines, in reading mode.
      if reading and config.options.render.math then
         if line:match('^%s*%$%$%s*$') then
            mathblock = not mathblock
            mark(buf, row, 0, { end_col = #line, conceal = '' })
            return
         elseif mathblock then
            mark(buf, row, 0, { end_col = #line, conceal = '' })
            mark(buf, row, 0, { virt_text = { { '  ' .. require('tektite.mathtext').convert(line), 'TektiteMath' } }, virt_text_pos = 'inline' })
            return
         end
      end
      render_links(buf, vault, from_rel, row, line)
      for _, t in ipairs(parse.line_tags(line)) do
         mark(buf, row, t.s - 1, { end_col = t.e, hl_group = 'TektiteTag' })
      end
      if opts.highlights then
         render_highlights(buf, row, line)
      end
      if opts.footnotes then
         render_footnotes(buf, row, line, reading)
      end
      callout = render_line(buf, row, line, reading, width, callout)
   end)
end

-- Code fences. With 'conceallevel' set, the Treesitter markdown query hides
-- both fence lines of a block unless the cursor is on them, so the fences
-- vanish while a block is being written. Guard the query's fence patterns
-- with a predicate that fails in a note in editing mode; reading mode and
-- other markdown buffers conceal as before.
local fences_patched = false
local fence_files -- the query files the patch was last made from

-- Restart a running highlighter: it keeps the query it started with and the
-- lines it has already concealed.
local function restart_highlighter(buf)
   local hl = vim.treesitter.highlighter.active[buf]
   if hl then
      local lang = hl.tree:lang()
      vim.treesitter.stop(buf)
      vim.treesitter.start(buf, lang)
   end
end

local function patch_fences(buf)
   if not config.options.render.code_fences then
      return
   end
   local query = vim.treesitter.query
   pcall(function()
      -- The patched query takes the place of Neovim's own lookup, so patch
      -- again when the files change (a plugin or parser added since).
      local files = query.get_files('markdown', 'highlights')
      local key = table.concat(files, '\n')
      if key == fence_files then
         return
      end
      fence_files = key
      local src = {}
      for _, file in ipairs(files) do
         src[#src + 1] = util.read(file)
      end
      -- The directives stay as written: Neovim looks for them in the query.
      local text, n = table.concat(src, '\n'):gsub(
         '%(#set! conceal ""%)%s*%(#set! conceal_lines ""%)',
         '(#tektite-fence-conceal?)\n  %0'
      )
      if n == 0 and not fences_patched then
         return
      end
      if n > 0 then
         query.add_predicate('tektite-fence-conceal?', function(_, _, source)
            return not (type(source) == 'number' and vim.b[source].tektite_mode == 'editing')
         end, { force = true })
      end
      query.set('markdown', 'highlights', text)
      fences_patched = n > 0
      restart_highlighter(buf)
   end)
end

-- A note changed mode: conceal or show its code fences again.
function M.mode_changed(buf)
   if fences_patched then
      pcall(restart_highlighter, buf)
   end
end

local attached = {}

function M.attach(buf, vault)
   patch_fences(buf)
   if attached[buf] then
      M.refresh(buf)
      return
   end
   attached[buf] = true
   local group = vim.api.nvim_create_augroup('tektite.render.' .. buf, { clear = true })
   local refresh = util.debounce(80, function() M.refresh(buf) end)
   vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'BufWinEnter' }, {
      group = group,
      buffer = buf,
      callback = refresh,
   })
   -- A drawing in reading mode shows one line: a click below the preview
   -- would put the cursor on a hidden line and scroll the preview away.
   vim.api.nvim_create_autocmd('CursorMoved', {
      group = group,
      buffer = buf,
      callback = function()
         local row = vim.b[buf].tektite_drawing_row
         if row and vim.api.nvim_win_get_cursor(0)[1] ~= row + 1 then
            pcall(vim.api.nvim_win_set_cursor, 0, { row + 1, 0 })
         end
      end,
   })
   vim.api.nvim_create_autocmd('User', {
      group = group,
      pattern = 'TektiteIndexChanged',
      callback = function(ev)
         if not vim.api.nvim_buf_is_valid(buf) then
            return true
         end
         if (ev.data or {}).root == vault.root and vim.fn.bufwinid(buf) ~= -1 then
            refresh()
         end
      end,
   })
   vim.api.nvim_create_autocmd('BufWipeout', {
      group = group,
      buffer = buf,
      callback = function()
         attached[buf] = nil
         pcall(vim.api.nvim_del_augroup_by_id, group)
      end,
   })
   M.refresh(buf)
end

return M
