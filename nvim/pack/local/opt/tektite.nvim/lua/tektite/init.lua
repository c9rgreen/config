-- tektite — an Obsidian-vault workspace for Neovim: file explorer, note
-- tabs, wikilinks, backlinks, outline, tags, graph view, quick switcher,
-- vault search, daily notes and a command palette, over a plain folder of
-- Markdown files.

local config = require('tektite.config')

local M = {}

local initialized = false

local function init()
   if initialized then
      return
   end
   initialized = true
   require('tektite.hl').setup()
   require('tektite.workspace').setup_autocmds()
   require('tektite.excalidraw').setup()
   vim.api.nvim_create_autocmd('ColorScheme', {
      group = vim.api.nvim_create_augroup('tektite.hl', { clear = true }),
      callback = function() require('tektite.hl').setup() end,
   })
end

M.setup_if_needed = init

function M.setup(opts)
   config.setup(opts)
   init()
end

-- Open the workspace. `arg` may be a vault folder, a note inside one, an
-- Obsidian vault name, or nil (cwd vault, else Obsidian's last vault).
function M.open(arg)
   init()
   local vault = require('tektite.vault')
   local root, note = vault.locate(arg)
   if not root then
      require('tektite.util').warn('No vault at ' .. tostring(arg))
      return
   end
   return require('tektite.workspace').open(root, note)
end

-- Run an action (see :Tektite palette), opening the workspace if needed.
function M.run(name, ...)
   init()
   return require('tektite.actions').run(name, ...)
end

-- Statusline component: "READING · 312 words · 4 backlinks".
function M.status()
   return require('tektite.tabs').status(vim.api.nvim_get_current_buf())
end

-- :Tektite [subcommand] [args]
local subcommands = {
   open = function(args) M.open(args) end,
   note = function(args)
      local ws = require('tektite.actions').ws()
      local rel = ws.vault:resolve(args)
      if rel then
         ws:open_note(rel)
      elseif args ~= '' then
         rel = ws.vault:create_note(args, { from = ws:current_rel() })
         if rel then
            ws:open_note(rel)
         end
      else
         M.run('open_switcher')
      end
   end,
   search = function(args) init(); require('tektite.actions').open_search(args) end,
   daily = function(args) M.run('daily_note', args ~= '' and args or nil) end,
   graph = function() M.run('open_graph') end,
   ['local-graph'] = function() M.run('open_local_graph') end,
   palette = function() M.run('open_palette') end,
   rename = function(args)
      local ws = require('tektite.actions').ws()
      if args ~= '' then
         local rel = ws:current_rel()
         if rel then
            require('tektite.ops').rename(ws, rel, args)
         end
      else
         M.run('rename_note')
      end
   end,
   vaults = function() M.run('open_vaults') end,
   uri = function(args) init(); require('tektite.ops').handle_uri(args) end,
}

function M.command(cmd)
   init()
   local sub, rest = cmd.args:match('^(%S+)%s*(.-)%s*$')
   if not sub then
      return M.open(nil)
   end
   if subcommands[sub] then
      return subcommands[sub](rest)
   end
   local actions = require('tektite.actions')
   local name = sub:gsub('-', '_')
   if actions.list[name] then
      init()
      return actions.run(name, rest ~= '' and rest or nil)
   end
   if sub:match('^obsidian://') then
      init()
      return require('tektite.ops').handle_uri(sub)
   end
   return M.open(cmd.args)
end

function M.complete(arg_lead, line)
   local words = vim.split(line, '%s+', { trimempty = false })
   if #words <= 2 then
      local out = vim.tbl_keys(subcommands)
      for name in pairs(require('tektite.actions').list) do
         out[#out + 1] = name
      end
      table.sort(out)
      out = vim.tbl_filter(function(s) return vim.startswith(s, arg_lead) end, out)
      for _, d in ipairs(vim.fn.getcompletion(arg_lead, 'dir')) do
         out[#out + 1] = d
      end
      return out
   end
   if words[2] == 'note' then
      local ws = require('tektite.workspace').current()
      if ws then
         local names = {}
         for _, f in ipairs(ws.vault:notes()) do
            names[#names + 1] = ws.vault:link_text(f.rel)
         end
         local lead = table.concat(vim.list_slice(words, 3), ' ')
         return vim.fn.matchfuzzy(names, lead)
      end
   elseif words[2] == 'open' then
      return vim.fn.getcompletion(arg_lead, 'dir')
   end
   return {}
end

return M
