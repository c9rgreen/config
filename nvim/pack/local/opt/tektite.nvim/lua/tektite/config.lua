-- tektite.config — defaults and user options.

local M = {}

M.defaults = {
   -- Vault to open when :Tektite gets no path and the cwd is not inside a
   -- vault. nil falls back to the vault Obsidian last had open.
   vault = nil,

   -- 'reading' renders the note and makes it read-only until you start
   -- editing (i, a, o, ... or <C-e>); 'editing' opens notes ready to type.
   default_mode = 'reading',

   -- Save a modified note when you leave its buffer or Neovim loses focus.
   auto_save = true,

   -- Excalidraw drawings (*.excalidraw.md). Previews need the glimpse image
   -- plugin and @excalidraw/cli (npm install -g @excalidraw/cli).
   excalidraw = {
      enabled = true,
      cli = 'excalidraw', -- the CLI's command
      theme = 'auto', -- 'auto' follows 'background', or 'light' / 'dark'
      -- Size caps in cells. nil fits the window: a drawing file fills it, an
      -- embed leaves room for its link line.
      max_width = nil,
      max_height = nil,
   },

   -- Soft-wrap notes at the window edge.
   wrap = true,

   -- Show key hints in the sidebar statuslines.
   hints = true,

   -- Draw the window bars (note tabs, explorer, side panel, graph) in
   -- powerline style: blocks joined by wedges, which need a font with the
   -- powerline glyphs.
   powerline = false,

   -- Mouse actions beyond Neovim's own: right-click menus, middle-click to
   -- open in a split, Ctrl-click to follow a link, a click in reading mode
   -- to follow a link or toggle a task, and dragging to pan the graph.
   mouse = true,

   -- File and folder icons from mini.icons: 'auto' uses them when
   -- require('mini.icons').setup() has run; true also warns when it has
   -- not; false turns them off.
   icons = 'auto',

   explorer = {
      enabled = true, -- open with the workspace
      width = 30,
      -- modified | created | name, each _asc or _desc. Folders stay alphabetical.
      sort = 'modified_desc',
      show_attachments = true, -- list non-markdown files too
      indent_guides = true, -- draw a line down each open folder's contents
   },

   panel = {
      enabled = true,
      width = 40,
      -- Views the side panel cycles through, in order.
      views = { 'outline', 'backlinks', 'tags', 'links' },
      default = 'outline',
   },

   -- Folders skipped when indexing. A folder that is not an Obsidian vault
   -- also skips the entries of its .gitignore.
   ignore = { '.git', '.obsidian', '.trash', 'node_modules' },
   ignore_non_vault = { 'target', 'dist', 'build', 'vendor' },

   -- nil reads .obsidian/daily-notes.json. Formats use moment.js tokens,
   -- as Obsidian does (YYYY-MM-DD, dddd, MMM Do, ...).
   daily = { folder = nil, format = nil, template = nil },

   -- Where new notes go. nil reads newFileLocation from .obsidian/app.json.
   -- 'root' | 'current' | a folder path relative to the vault.
   new_note_location = nil,

   -- What deleting a note does. nil reads trashOption from .obsidian/app.json.
   -- 'system' | 'local' (the vault's .trash folder) | 'none' (delete).
   trash = nil,

   -- What the pickers (switcher, search, palette, ...) open in: 'auto' uses
   -- mini.pick when require('mini.pick').setup() has run, 'mini' also warns
   -- when it has not, and 'builtin' keeps tektite's own picker.
   picker = 'auto',

   render = {
      enabled = true, -- link, tag, task, bullet, heading and callout decorations
      math = true, -- $...$ to Unicode in reading mode
      rule = true, -- --- as a full-width line in reading mode
      code_fences = true, -- keep ``` fences visible while editing (hidden when reading)
      -- Heading marker: a one-cell symbol drawn for each # (## shows as §§),
      -- a list with one symbol per level ({ '§', '¶', ... }), or false to
      -- hide the marker. The raw #s come back on the cursor line in editing.
      heading = '§',
      link_icons = true, -- mini.icons glyph before links (needs icons on)
      -- Task checkbox icons: 'auto' (Nerd Font glyphs when mini.icons is set
      -- up, else Unicode), 'nerd', 'unicode', or per state, e.g.
      -- { ['/'] = { '◐', 'DiagnosticWarn' }, x = { '✔', 'DiagnosticOk', true } }
      -- (the third field strikes the text through).
      tasks = 'auto',
      comments = true, -- %%comments%% hidden in reading mode, dimmed while editing
      highlights = true, -- ==highlights== with the markers hidden
      footnotes = true, -- [^1] as a superscript in reading mode
      mermaid = true, -- label and colour ```mermaid blocks
   },

   graph = {
      labels = true,
      unresolved = true,
      tags = false,
      local_depth = 1,
      -- Milliseconds of layout work per animation frame.
      budget = 12,
   },

   -- Key bindings. Each table maps lhs -> action name (see :Tektite palette
   -- or :h tektite-actions). Set an entry to false to drop it.
   keys = {
      -- 'leader' binds the leader-key menu below. 'emeraldian' also binds the
      -- Ctrl shortcuts of the Emeraldian TUI (Ctrl-p palette, Ctrl-t
      -- switcher, Ctrl-n new note, Ctrl-g graph, ...), which shadow some
      -- Vim defaults.
      preset = 'leader',

      -- In every workspace buffer: notes, explorer, side panel and graph.
      global = {
         ['<leader>ff'] = 'open_switcher',
         ['<leader>fg'] = 'open_search',
         ['<leader>/'] = 'find_in_note',
         ['<leader>e'] = 'focus_explorer',
         ['<leader>g'] = 'open_graph',
         ['<leader>G'] = 'open_local_graph',
         ['<leader>p'] = 'open_palette',
         ['<leader>n'] = 'new_note',
         ['<leader>d'] = 'daily_note',
         ['<leader>w'] = 'save',
         ['<leader>o'] = 'focus_panel',
         ['<leader>k'] = 'cycle_side_panel',
         ['<leader>x'] = 'close_tab',
         ['<leader>X'] = 'reopen_closed_tab',
         ['<leader>r'] = 'refresh',
         ['<leader>[' ] = 'toggle_left_sidebar',
         ['<leader>]'] = 'toggle_right_sidebar',
         ['<leader>?'] = 'help',
         ['<F1>'] = 'help',
         ['<F5>'] = 'refresh',
         ['<F8>'] = 'toggle_focus_mode',
         ['[b'] = 'previous_tab',
         [']b'] = 'next_tab',
         ['<M-Left>'] = 'back',
         ['<M-Right>'] = 'forward',
         ['<X1Mouse>'] = 'back',
         ['<X2Mouse>'] = 'forward',
      },

      -- In note buffers only (normal mode).
      note = {
         ['<CR>'] = 'follow_link',
         ['gf'] = 'follow_link',
         ['<C-e>'] = 'toggle_mode',
         ['<leader>R'] = 'rename_note',
         ['<leader>D'] = 'delete_note',
         ['<leader>c'] = 'toggle_task',
         ['K'] = 'preview_footnote',
         ['<leader>l'] = 'insert_link',
         ['<leader>O'] = 'open_in_obsidian',
         ['<leader>id'] = 'insert_date',
         ['<leader>it'] = 'insert_time',
      },
      -- Insert mode, in notes.
      insert = {
         ['<C-g>d'] = 'insert_date',
         ['<C-g>t'] = 'insert_time',
      },
   },

   -- Insert-mode helpers in notes: list continuation on <CR>, list nesting
   -- on <Tab>/<S-Tab>, [[ completion; and in Visual mode <C-b> bold,
   -- <C-i> italic, <C-k> wrap as a link.
   editing = {
      list_continuation = true,
      list_indent = true,
      link_completion = true,
      visual_format = true,
      -- Formats for insert_date / insert_time (moment.js tokens). nil: the
      -- dateFormat / timeFormat of .obsidian/templates.json, else
      -- YYYY-MM-DD and HH:mm.
      date_format = nil,
      time_format = nil,
   },
}

-- Extra bindings for keys.preset = 'emeraldian'.
M.emeraldian_keys = {
   global = {
      ['<C-p>'] = 'open_palette',
      ['<C-t>'] = 'open_switcher',
      ['<C-n>'] = 'new_note',
      ['<C-s>'] = 'save',
      ['<C-g>'] = 'open_graph',
      ['<C-k>'] = 'cycle_side_panel',
      ['<C-f>'] = 'find_in_note',
      ['<F3>'] = 'close_tab',
      ['<C-PageDown>'] = 'next_tab',
      ['<C-PageUp>'] = 'previous_tab',
      ['<C-Tab>'] = 'next_tab',
      ['<C-S-Tab>'] = 'previous_tab',
      ['<C-S-t>'] = 'reopen_closed_tab',
      ['<C-S-f>'] = 'open_search',
      ['<C-S-g>'] = 'open_local_graph',
      ['<F11>'] = 'toggle_focus_mode',
   },
   note = {},
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
   M.options = vim.tbl_deep_extend('force', vim.deepcopy(M.defaults), opts or {})
   return M.options
end

-- The merged key table for one scope, with the preset applied and
-- false entries removed.
function M.keys(scope)
   local o = M.options.keys
   local merged = vim.deepcopy(o[scope] or {})
   if o.preset == 'emeraldian' then
      for lhs, action in pairs(M.emeraldian_keys[scope] or {}) do
         if merged[lhs] == nil then
            merged[lhs] = action
         end
      end
   end
   for lhs, action in pairs(merged) do
      if not action then
         merged[lhs] = nil
      end
   end
   return merged
end

return M
