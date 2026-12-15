-- :checkhealth tektite

local M = {}

function M.check()
   local h = vim.health
   h.start('tektite')
   if vim.fn.has('nvim-0.11') == 1 then
      h.ok('Neovim ' .. tostring(vim.version()))
   else
      h.error('Neovim 0.11 or later is required')
   end
   if vim.fn.executable('rg') == 1 then
      h.ok('rg (ripgrep) found: fast vault search')
   else
      h.info('rg (ripgrep) not found: vault search uses a slower Lua search')
   end
   if _G.MiniPick then
      h.ok('mini.pick is set up: pickers open in it')
   else
      h.info("mini.pick is not set up: pickers use tektite's own")
   end
   if pcall(require, 'mini.fuzzy') then
      h.ok('mini.fuzzy found: used for fuzzy matching')
   else
      h.info('mini.fuzzy not found: fuzzy matching uses matchfuzzypos()')
   end

   h.start('tektite: Excalidraw previews')
   local opts = require('tektite.config').options.excalidraw
   if not opts.enabled then
      h.info('Disabled (excalidraw.enabled = false)')
      return
   end
   local ex = require('tektite.excalidraw')
   if ex.has_glimpse() then
      h.ok('glimpse found: previews are drawn')
   else
      h.warn('glimpse not found: drawings show a label but no preview')
   end
   if vim.fn.executable(opts.cli) == 1 then
      h.ok(opts.cli .. ' found')
   else
      h.warn(opts.cli .. ' not found', { 'npm install -g @excalidraw/cli' })
   end
   h.info('Cache: ' .. ex.cache_dir)
end

return M
