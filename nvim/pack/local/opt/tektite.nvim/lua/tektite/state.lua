-- tektite.state — per-vault UI state kept between sessions (expanded
-- folders, explorer sort, side panel view, last note). Stored outside the
-- vault, in stdpath('state')/tektite/state.json, or $TEKTITE_STATE_FILE.

local util = require('tektite.util')

local M = {}

local data
local function path()
   return vim.env.TEKTITE_STATE_FILE or util.join(vim.fn.stdpath('state'), 'tektite', 'state.json')
end

local function load()
   if not data then
      data = util.read_json(path()) or {}
      data.vaults = data.vaults or {}
   end
   return data
end

local save = util.debounce(300, function()
   util.write_json(path(), load())
end)

function M.vault(root)
   local d = load()
   d.vaults[root] = d.vaults[root] or {}
   local v = d.vaults[root]
   v.expanded = v.expanded or {}
   return v
end

function M.set(root, key, value)
   M.vault(root)[key] = value
   save()
end

function M.save()
   save()
end

function M.flush()
   if data then
      util.write_json(path(), data)
   end
end

return M
