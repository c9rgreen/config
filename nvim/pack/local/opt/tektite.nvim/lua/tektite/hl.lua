-- tektite.hl — highlight groups. All link to standard groups by default,
-- so the workspace follows whatever colorscheme is active (the
-- colorscheme is the theme); override any of them in your config.

local M = {}

local groups = {
   TektiteFolder = 'Directory',
   TektiteNote = 'Normal',
   TektiteAttachment = 'Comment',
   TektiteCurrent = 'Title',
   TektiteMarker = 'NonText',
   TektiteIndentGuide = 'NonText',
   TektiteLink = '@markup.link.label',
   TektiteLinkUnresolved = 'Comment',
   TektiteTag = '@markup.link',
   TektiteTaskOpen = '@markup.list.unchecked',
   TektiteTaskDone = '@markup.list.checked',
   TektiteTaskProgress = 'DiagnosticWarn',
   TektiteTaskCancelled = 'Comment',
   TektiteTaskForward = 'DiagnosticInfo',
   TektiteTaskImportant = 'DiagnosticError',
   TektiteTaskQuestion = 'DiagnosticWarn',
   TektiteTaskStar = 'DiagnosticWarn',
   TektiteBullet = '@markup.list',
   TektiteMath = '@markup.math',
   TektiteRule = 'NonText',
   TektiteComment = 'Comment',
   TektiteHighlight = 'Search',
   TektiteFootnote = 'Special',
   TektiteMermaid = 'Special',
   TektiteMermaidCode = 'String',
   TektiteExcalidraw = 'Special',
   TektiteCalloutNote = 'DiagnosticInfo',
   TektiteCalloutTip = 'DiagnosticHint',
   TektiteCalloutOk = 'DiagnosticOk',
   TektiteCalloutWarn = 'DiagnosticWarn',
   TektiteCalloutError = 'DiagnosticError',
   TektiteCalloutQuote = 'Comment',
   TektiteH1 = '@markup.heading.1.markdown',
   TektiteH2 = '@markup.heading.2.markdown',
   TektiteH3 = '@markup.heading.3.markdown',
   TektiteH4 = '@markup.heading.4.markdown',
   TektiteH5 = '@markup.heading.5.markdown',
   TektiteH6 = '@markup.heading.6.markdown',
   TektitePanelTitle = 'Title',
   TektitePanelTab = 'Comment',
   TektitePanelTabActive = 'TabLineSel',
   TektiteContext = 'Comment',
   TektiteCount = 'Comment',
   TektiteHint = 'Comment',
   TektiteHintKey = 'Special',
   TektiteTab = 'TabLine',
   TektiteTabActive = 'TabLineSel',
   TektiteTabModified = 'WarningMsg',
   TektiteTabFill = 'TabLineFill',
   TektiteStatus = 'Comment',
   TektiteMode = 'ModeMsg',
   TektitePickerSel = 'PmenuSel',
   TektitePickerMatch = 'PmenuMatch',
   TektitePickerCreate = 'Special',
   TektiteGraphNode = 'Function',
   TektiteGraphCurrent = 'Title',
   TektiteGraphUnresolved = 'Comment',
   TektiteGraphTag = 'Special',
   TektiteGraphEdge = 'NonText',
   TektiteGraphEdgeActive = 'Special',
   TektiteGraphSelected = 'Search',
   TektiteGraphLabel = 'Normal',
   TektiteGraphLabelDim = 'Comment',
}

function M.setup()
   for name, link in pairs(groups) do
      vim.api.nvim_set_hl(0, name, { link = link, default = true })
   end
   -- Done and cancelled task text: dimmed like Comment and struck through.
   local comment = vim.api.nvim_get_hl(0, { name = 'Comment', link = false })
   vim.api.nvim_set_hl(0, 'TektiteTaskDoneText', {
      fg = comment.fg, ctermfg = comment.ctermfg, strikethrough = true, default = true,
   })

   -- The powerline window bars (tektite.bar): block A for the active tab or
   -- title, block B for details, and the fill between them, taken from the
   -- statusline's mode, info and filename blocks when mini.statusline
   -- defines them. Each wedge has the nearer block's background as its
   -- foreground over the farther one's.
   local function get(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
   local function block(name, fallback)
      local hl = get(name)
      return hl.bg and { fg = hl.fg, bg = hl.bg } or fallback
   end
   local a = block('MiniStatuslineModeNormal', { fg = get('Normal').bg, bg = get('Title').fg })
   local b = block('MiniStatuslineDevinfo', { fg = get('StatusLine').fg, bg = get('StatusLine').bg })
   local fill = block('MiniStatuslineFilename', { fg = get('Normal').fg, bg = get('CursorLine').bg })
   local bar = {
      TektiteBarA = { fg = a.fg, bg = a.bg, bold = true },
      TektiteBarB = b,
      TektiteBarFill = fill,
      TektiteBarDim = { fg = comment.fg, bg = fill.bg },
      TektiteBarAStart = { fg = fill.bg, bg = a.bg },
      TektiteBarASep = { fg = a.bg, bg = b.bg },
      TektiteBarAEnd = { fg = a.bg, bg = fill.bg },
      TektiteBarBSep = { fg = b.bg, bg = fill.bg },
   }
   for name, hl in pairs(bar) do
      hl.default = true
      vim.api.nvim_set_hl(0, name, hl)
   end
end

return M
