-- tektite.icons — file and folder icons from mini.icons, when it is set up.
--
-- config.icons: 'auto' (use mini.icons if require('mini.icons').setup()
-- has run), true (the same, but warn when it has not) or false (no icons).

local config = require('tektite.config')

local M = {}

local warned = false

local function provider()
   local opt = config.options.icons
   if opt == false then
      return nil
   end
   if _G.MiniIcons and type(_G.MiniIcons.get) == 'function' then
      return _G.MiniIcons
   end
   if opt == true and not warned then
      warned = true
      require('tektite.util').warn("icons = true, but mini.icons is not set up (call require('mini.icons').setup())")
   end
   return nil
end

function M.enabled()
   return provider() ~= nil
end

-- Whether Nerd Font glyphs can be used: mini.icons is set up with glyphs
-- (not its 'ascii' style).
function M.nerd()
   local p = provider()
   return p ~= nil and not (type(p.config) == 'table' and p.config.style == 'ascii')
end

local function get(category, name)
   local p = provider()
   if not p then
      return nil, nil
   end
   local ok, icon, hl = pcall(p.get, category, name)
   if not ok then
      return nil, nil
   end
   return icon, hl
end

-- Icon and highlight group for a file (by name or path).
function M.file(path)
   return get('file', require('tektite.util').basename(path))
end

-- Icon and highlight group for a folder.
function M.dir(path)
   return get('directory', require('tektite.util').basename(path))
end

-- Icon for a picker item: { text, hl } or nil.
function M.item_file(path)
   local icon, hl = M.file(path)
   return icon and { icon, hl } or nil
end

function M.item_dir(path)
   local icon, hl = M.dir(path)
   return icon and { icon, hl } or nil
end

return M
