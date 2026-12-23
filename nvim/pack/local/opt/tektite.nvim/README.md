# tektite.nvim

An Obsidian-vault workspace for Neovim. It works on a plain folder of
Markdown files. Nothing is imported, there is no database, and nothing is
written into the vault except the notes you edit. Obsidian can stay open on
the same folder, because a file watcher keeps the index up to date.

tektite gives Neovim the features of the
[Emeraldian](https://emeraldian-tui.github.io/) terminal UI. It does not
copy Emeraldian's own editor; Neovim does the editing:

| Emeraldian | tektite |
| --- | --- |
| File explorer: sort, filter, fold | Left sidebar. `s` sort, `/` live filter, `Space` fold, `H`/`L` collapse or expand all |
| Note tabs | Winbar tabs of the vault buffers you have open. Click a tab, middle-click to close, right-click for a menu, `[b` `]b` to step. `:bd` closes a tab without changing the window layout |
| Side panel: Outline, Backlinks, Tags | Right sidebar with Outline, Backlinks (with context lines), Tags and Links. `<` `>` cycle the views |
| Reading and editing modes | `<C-e>` toggles. Reading mode renders the note and is read-only. `i`/`a`/`o` start editing |
| Wikilinks, aliases, `#heading`, `^block` | `<CR>`/`gf` follow a link. A missing note is created. Unresolved links are dimmed |
| `[[` completion | Note names, aliases and attachments. After `#`, the headings of that note |
| Rename rewrites links | `<leader>R`, or `r` in the explorer, also for folders. Wikilinks and Markdown links are rewritten |
| Quick switcher, find in note, vault search | `<leader>ff`, `<leader>/` (press `<C-f>` there to search the vault), `<leader>fg` (ripgrep) |
| Command palette | `<leader>p`, which lists every action and its keys |
| Insert date / time | `<leader>id` / `<leader>it`, or `<C-g>d` / `<C-g>t` in Insert mode. Formats from `.obsidian/templates.json`, else `YYYY-MM-DD` / `HH:mm` |
| Daily note | `<leader>d`. Folder, format and template come from `.obsidian/daily-notes.json` |
| Graph and local graph | `<leader>g` / `<leader>G`. Force-directed layout drawn in braille. Click to select, double-click to open, drag to pan, wheel to zoom, right-click for a menu |
| Mouse | Right-click menus in the explorer, side panel, tabs, graph and on links. Middle-click opens in a vertical split. In reading mode a click follows a link or toggles a task; `<C-LeftMouse>` follows a link while editing. Click the explorer header to change the sort. The mouse's back and forward buttons jump back and forward |
| Focus mode | `<F8>` hides the sidebars, tabs and statusline |
| Comments, highlights, footnotes, Mermaid | `%%comments%%` hidden in reading mode and dimmed while editing; `==highlights==` coloured; footnotes as superscripts, `<CR>` jumps between a reference and its definition, `K` previews one; a label for ` ```mermaid ` blocks (the diagram is not drawn) |
| Excalidraw drawings | `![[Drawing.excalidraw]]` embeds are drawn inline, and a drawing file shows its picture in reading mode, redrawn when the file changes. Needs the glimpse image module and `@excalidraw/cli` (see Requirements) |
| Headings, callouts, tasks, math | `§` heading markers (`##` shows as `§§`), mini.icons glyphs before links, callout icons and colours, task checkboxes with an icon per state (`[ ]` `[x]` `[/]` `[-]` `[>]` `[<]` `[!]` `[?]` `[*]`; Nerd Font glyphs with mini.icons, done and cancelled struck through), `$…$` typeset as Unicode in reading mode |
| Themes | Your colorscheme. Highlight groups link to standard groups or take their colors from them |
| `obsidian://` URIs, open in Obsidian | `nvim 'obsidian://open?vault=Notes&file=Idea'`, `<leader>O` opens the note in Obsidian |
| Vim mode, `:w`, `:q` … | Neovim |

tektite does not include Emeraldian's LLM assistant, its inline image and
Mermaid diagram rendering, or its ex-command emulation, since Neovim has its
own.

## Requirements

- Neovim 0.11 or later. The tests run on 0.13.
- Optional: `rg` (ripgrep) for vault search. Without it, a slower Lua search
  is used.
- Optional: [mini.pick](https://github.com/nvim-mini/mini.pick) and
  [mini.fuzzy](https://github.com/nvim-mini/mini.fuzzy). Every picker
  (switcher, search, find in note, tags, links, palette, vaults) opens in
  mini.pick once `require('mini.pick').setup()` has run, and matches with
  mini.fuzzy when mini.nvim is installed. Without them tektite uses its own
  picker.
- Optional: [mini.icons](https://github.com/nvim-mini/mini.icons) for file and
  folder icons in the explorer, pickers, side panel and tabs. They appear on
  their own once `require('mini.icons').setup()` has run.
- Optional, for Excalidraw previews: an image module offering
  `require('glimpse').register_provider()` to draw them, and
  [`@excalidraw/cli`](https://www.npmjs.com/package/@excalidraw/cli)
  (`npm install -g @excalidraw/cli`, which needs Chrome, Chromium, Edge or
  Firefox) to render them. `:checkhealth tektite` says what is missing.

## Install

With `vim.pack`:

```lua
vim.pack.add({ 'https://github.com/<you>/tektite.nvim' })
require('tektite').setup()
```

To try it from a local checkout:

```lua
vim.opt.rtp:prepend('~/Developer/tektite.nvim')
require('tektite').setup()
```

`setup()` is optional. `:Tektite` works without it and uses the defaults.

## Use

```vim
:Tektite                 " vault containing the cwd, else the `vault` option, else Obsidian's last vault
:Tektite ~/Notes         " a vault folder
:Tektite ~/Notes/Plan.md " a note, opened in the vault that contains it
:Tektite Notes           " a vault by the name Obsidian knows it by
:Tektite note Project Ideas
:Tektite search quarterly
:Tektite daily           " today; :Tektite daily -1 for yesterday
:Tektite graph | :Tektite local-graph
:Tektite vaults          " pick from Obsidian's vault list
:Tektite <action>        " any palette action, e.g. :Tektite toggle_focus_mode
```

From the shell: `nvim +'Tektite ~/Notes'` or
`nvim 'obsidian://open?vault=Notes&file=Ideas'`.

Each vault opens in its own tab page, with its own working directory
(`:tcd`).

## Keys

All mappings are buffer-local: they exist only in tektite's windows.
`<leader>?` or `<F1>` (`?` in a sidebar or the graph) lists the keys for the
window you are in, and the palette (`<leader>p`) lists every action with its
keys. `:h tektite-mappings` has the full reference, including the editing
helpers, the picker and the `emeraldian` preset.

Everywhere in the workspace (`keys.global`):

| Keys | Action |
| --- | --- |
| `<leader>ff` / `<leader>fg` / `<leader>/` | Quick switcher / search all notes / find in note (`<C-f>` there searches the vault) |
| `<leader>p` | Command palette |
| `<leader>n` / `<leader>d` / `<leader>w` | New note / daily note / save |
| `[b` `]b` | Previous / next tab |
| `<leader>x` / `<leader>X` | Close tab / reopen closed tab |
| `<M-Left>` `<M-Right>` `<X1Mouse>` `<X2Mouse>` | Jump back / forward |
| `<leader>e` / `<leader>o` | Focus the explorer / side panel |
| `<leader>k` | Next side panel view |
| `<leader>[` / `<leader>]` | Toggle the explorer / side panel |
| `<F8>` | Focus mode |
| `<leader>g` / `<leader>G` | Graph / local graph |
| `<leader>r`, `<F5>` | Reload the vault |
| `<leader>?`, `<F1>` | Key help |

In notes (`keys.note`, `keys.insert`):

| Keys | Action |
| --- | --- |
| `<CR>`, `gf` | Follow link, footnote, tag or URL |
| `<C-e>` | Toggle reading / editing (`i` `a` `o` … also start editing) |
| `K` | Preview footnote |
| `<leader>c` | Toggle task checkbox |
| `<leader>l` | Insert link to a note |
| `<leader>id` / `<leader>it` | Insert date / time (`<C-g>d` / `<C-g>t` in Insert mode) |
| `<leader>R` / `<leader>D` | Rename (updates links) / delete note |
| `<leader>O` | Open in Obsidian |

The explorer, side panel and graph have their own single-letter keys; press
`?` in them, or see `:h tektite-mappings-explorer`, `-panel` and `-graph`.

To change a key, map it to an action name; to remove one, set it to `false`:

```lua
require('tektite').setup({
  keys = {
    global = { ['<leader>w'] = false, ['<leader>s'] = 'save' },
    note = { ['<leader>t'] = 'toggle_task' },
  },
})
```

Action names are in `:h tektite-actions`, or run `:Tektite <Tab>`.

## Configuration

These are the defaults. Pass only what you want to change:

```lua
require('tektite').setup({
  vault = nil,              -- vault to open when the cwd is not in one; nil: Obsidian's last vault
  default_mode = 'reading', -- or 'editing'
  auto_save = true,         -- save notes on BufLeave / FocusLost
  wrap = true,
  hints = true,             -- key hints in the sidebar statuslines (clickable)
  powerline = false,        -- window bars in powerline style (needs a font with the powerline glyphs)
  mouse = true,             -- right-click menus, middle-click splits, Ctrl-click and reading-mode click on links, graph dragging
  icons = 'auto',           -- mini.icons file/folder icons when it is set up; true | false
  explorer = { enabled = true, width = 30, sort = 'modified_desc', show_attachments = true, indent_guides = true },
  panel = { enabled = true, width = 40, views = { 'outline', 'backlinks', 'tags', 'links' }, default = 'outline' },
  daily = { folder = nil, format = nil, template = nil },  -- nil: read .obsidian/daily-notes.json
  ignore = { '.git', '.obsidian', '.trash', 'node_modules' },  -- names to skip, besides dot-folders; see :h tektite-ignore
  ignore_non_vault = { 'target', 'dist', 'build', 'vendor' },  -- also skipped outside an Obsidian vault, as is its .gitignore
  new_note_location = nil,  -- nil: .obsidian/app.json newFileLocation; or 'root' | 'current' | 'folder/path'
  trash = nil,              -- nil: .obsidian/app.json trashOption; or 'system' | 'local' | 'none'
  picker = 'auto',          -- 'auto': every picker opens in mini.pick when it is set up; 'mini' | 'builtin'
  render = {
    enabled = true, math = true, rule = true,
    code_fences = true,     -- keep ``` fences visible while editing; reading mode hides them
    heading = '§',          -- drawn for each #; or one symbol per level { '§', '¶', ... }; false hides it
    link_icons = true,      -- mini.icons glyph before links (needs icons)
    tasks = 'auto',         -- checkbox icons: 'auto' | 'nerd' | 'unicode' | { [box] = { symbol, hl, strike } }
    comments = true,        -- %%comments%% hidden in reading mode, dimmed while editing
    highlights = true,      -- ==highlights==
    footnotes = true,       -- [^1] as a superscript in reading mode
    mermaid = true,         -- label and colour ```mermaid blocks
  },
  excalidraw = {
    enabled = true,
    cli = 'excalidraw',     -- the @excalidraw/cli command
    theme = 'auto',         -- 'auto' follows 'background'; or 'light' | 'dark'
    max_width = nil,        -- size caps in cells; nil fits the window
    max_height = nil,
  },
  graph = { labels = true, unresolved = true, tags = false, local_depth = 1, budget = 12 },
  keys = {
    preset = 'leader',      -- 'emeraldian' also binds <C-p>, <C-t>, <C-n>, <C-s>, <C-g>, <C-k>, <C-f>, ...
    global = { ['<leader>ff'] = 'open_switcher', --[[ ... ]] },  -- see Keys above
    note = { ['<CR>'] = 'follow_link', --[[ ... ]] },
    insert = { ['<C-g>d'] = 'insert_date', ['<C-g>t'] = 'insert_time' },  -- Insert mode in notes
  },
  editing = {
    list_continuation = true, list_indent = true, link_completion = true, visual_format = true,
    date_format = nil, time_format = nil,  -- nil: .obsidian/templates.json, else YYYY-MM-DD / HH:mm
  },
})
```

For your statusline, `require('tektite').status()` returns text like
`READING · 312 words · 4 backlinks`.

## Living alongside obsidian.nvim

tektite only attaches to notes opened inside a tektite tab page, and its
mappings are buffer-local. If obsidian.nvim manages the same vault, both
draw checkboxes and link concealment. To avoid that, set
`render = { enabled = false }` in tektite, or turn off obsidian.nvim's `ui`.

## Tests

```sh
nvim --headless -u NONE -i NONE -l tests/run.lua
```
