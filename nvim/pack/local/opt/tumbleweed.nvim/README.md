# tumbleweed.nvim

Taskwarrior and Timewarrior in Neovim. Both stay the only stores: every view
is read from `task export` or `timew export`, and every change is a `task` or
`timew` command, so the shell and Neovim always agree.

- `:Task` opens reports as buffers, grouped by project, with keys to finish,
  start, reschedule, tag, edit and print tasks. Enter opens a task as a form to
  edit in place. A calendar picks dates, and `R` renames a project
  on every task. There is also a picker and a panel.
- `:Task add` opens a float to capture tasks in. It completes and highlights
  attributes, previews the task with its dates resolved, and stays open for
  the next one. Paste a list to add a task per line.
- `:Timew` shows tracked time by day, with keys to edit it, a picker to switch
  what is tracked, timew's charts and a statusline section.

```lua
vim.cmd.packadd('tumbleweed.nvim')
require('tumbleweed').setup({ task = {}, time = {} }) -- optional
```

The plugin sets no global mappings. See `:help tumbleweed` for the keys,
options and Lua API.

It needs Taskwarrior 3 and Timewarrior. mini.pick is needed for the pickers,
and typst for printing.

## Tests

```sh
nvim --headless -u NONE -i NONE -l tests/run.lua
```
