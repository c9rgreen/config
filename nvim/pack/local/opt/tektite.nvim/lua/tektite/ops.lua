-- tektite.ops — file operations that keep the vault's links intact:
-- renaming notes and folders (rewriting every link that pointed at them),
-- deleting to the trash, and obsidian:// URIs.

local util = require('tektite.util')
local parse = require('tektite.parse')

local M = {}

local uv = vim.uv

local function loaded_buf(path)
   for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and util.normalize(vim.api.nvim_buf_get_name(buf)) == path then
         return buf
      end
   end
end

local function save_if_modified(path)
   local buf = loaded_buf(path)
   if buf and vim.bo[buf].modified then
      vim.api.nvim_buf_call(buf, function() vim.cmd('silent write') end)
   end
end

-- Link text for new_rel, keeping the style of the old target: a path when
-- the old link had one, else the shortest name that is unique.
local function new_target(vault, old_target, new_rel)
   if old_target:find('/') then
      local t = new_rel
      if not old_target:lower():match('%.md$') then
         t = t:gsub('%.md$', '')
      end
      return t
   end
   local t = vault:link_text(new_rel)
   if old_target:lower():match('%.md$') and new_rel:match('%.md$') then
      t = t .. '.md'
   end
   return t
end

-- Rewrite links in `lines` whose (lowercased) target is in `targets`
-- (target -> new rel). Returns new lines and the number of links changed.
local function rewrite_lines(vault, lines, targets)
   local count = 0
   local out = {}
   parse.walk(lines, function(lnum, line, kind)
      if kind ~= 'text' then
         out[lnum] = line
         return
      end
      line = line:gsub('(!?)%[%[([^%[%]]-)%]%]', function(bang, inner)
         local target, heading, alias = parse.split_wikilink(inner)
         local new_rel = targets[target:lower()]
         if not new_rel then
            return nil
         end
         count = count + 1
         local t = new_target(vault, target, new_rel)
         return bang .. '[[' .. t .. (heading and ('#' .. heading) or '') .. (alias and ('|' .. alias) or '') .. ']]'
      end)
      line = line:gsub('(!?)%[([^%[%]]*)%]%(([^()]*)%)', function(bang, text, dest)
         local d = vim.trim(dest)
         local angle = d:match('^<(.*)>$')
         d = angle or d
         if d:match('^%a[%w+.-]*:') then
            return nil
         end
         local path, heading = d:match('^(.-)#(.*)$')
         path = util.url_decode(path or d)
         local new_rel = targets[path:lower()]
         if not new_rel then
            return nil
         end
         count = count + 1
         local nd = angle and new_rel or util.url_encode(new_rel)
         if heading then
            nd = nd .. '#' .. heading
         end
         if angle then
            nd = '<' .. nd .. '>'
         end
         return bang .. '[' .. text .. '](' .. nd .. ')'
      end)
      out[lnum] = line
   end)
   return out, count
end

-- Move files: `moves` maps old rel -> new rel. Rewrites every link that
-- resolved to a moved file, updates loaded buffers, then the index.
function M.move(ws, moves)
   local vault = ws.vault
   local derived = vault:derived()

   -- Which link targets, in which notes, point at a moved file.
   local refs = {} -- from rel (old) -> { lower target -> new rel }
   for from, outs in pairs(derived.outgoing) do
      for _, o in ipairs(outs) do
         if o.to and moves[o.to] and o.target ~= '' then
            refs[from] = refs[from] or {}
            refs[from][o.target:lower()] = moves[o.to]
         end
      end
   end

   -- Save everything involved so nothing is lost or overwritten.
   for old in pairs(moves) do
      save_if_modified(vault:path(old))
   end
   for from in pairs(refs) do
      save_if_modified(vault:path(from))
   end

   -- Move on disk and carry loaded buffers along.
   for old, new in pairs(moves) do
      local op, np = vault:path(old), vault:path(new)
      if util.isfile(np) and op:lower() ~= np:lower() then
         util.warn(new .. ' already exists')
         return false
      end
   end
   for old, new in pairs(moves) do
      local op, np = vault:path(old), vault:path(new)
      vim.fn.mkdir(vim.fs.dirname(np), 'p')
      local ok, err = uv.fs_rename(op, np)
      if not ok then
         util.warn('Could not move ' .. old .. ': ' .. tostring(err))
         return false
      end
      local buf = loaded_buf(op)
      if buf then
         vim.api.nvim_buf_call(buf, function()
            vim.cmd('silent keepalt file ' .. vim.fn.fnameescape(np))
            vim.cmd('silent! write!')
         end)
      end
      vault:remove_file(old)
      vault:add_file(new)
      if new:match('%.md$') then
         vault:index_note(new)
      end
   end

   -- Rewrite the links.
   local links, notes = 0, 0
   for from, targets in pairs(refs) do
      local rel = moves[from] or from
      local path = vault:path(rel)
      local buf = loaded_buf(path)
      local lines
      if buf then
         lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      else
         lines = parse.split_lines(util.read(path) or '')
      end
      local new, n = rewrite_lines(vault, lines, targets)
      if n > 0 then
         links, notes = links + n, notes + 1
         if buf then
            local was = vim.bo[buf].modifiable
            vim.bo[buf].modifiable = true
            vim.api.nvim_buf_set_lines(buf, 0, -1, false, new)
            vim.bo[buf].modifiable = was
            vim.api.nvim_buf_call(buf, function() vim.cmd('silent write') end)
         else
            util.write(path, table.concat(new, '\n'))
         end
         vault:index_note(rel, new)
      end
   end
   vault:changed()
   return true, links, notes
end

function M.rename(ws, rel, new_name)
   local vault = ws.vault
   new_name = vim.trim(new_name)
   if new_name == '' then
      return
   end
   local ext = rel:match('%.[^./]+$') or ''
   local new_rel
   if new_name:find('/') then
      new_rel = util.clean_rel(new_name)
   else
      local dir = util.dirname_rel(rel)
      new_rel = (dir ~= '' and (dir .. '/') or '') .. new_name
   end
   if ext ~= '' and not new_rel:lower():match(vim.pesc(ext:lower()) .. '$') then
      new_rel = new_rel .. ext
   end
   if new_rel == rel then
      return
   end
   local ok, links, notes = M.move(ws, { [rel] = new_rel })
   if ok then
      util.notify(string.format('Renamed to %s; updated %d link%s in %d note%s', new_rel, links, links == 1 and '' or 's', notes, notes == 1 and '' or 's'))
   end
   return ok and new_rel
end

function M.rename_prompt(ws, rel)
   rel = rel or ws:current_rel()
   if not rel or not ws.vault.files[rel] then
      util.warn('No note to rename')
      return
   end
   local current = rel:match('%.md$') and util.stem(rel) or util.basename(rel)
   vim.ui.input({ prompt = 'Rename to: ', default = current }, function(name)
      if name and name ~= current then
         M.rename(ws, rel, name)
      end
   end)
end

-- Move a file into folder `dir` ('' is the vault root), keeping its name.
function M.move_to(ws, rel, dir)
   dir = util.clean_rel(vim.trim(dir or ''))
   local new_rel = (dir ~= '' and (dir .. '/') or '') .. util.basename(rel)
   if new_rel == rel then
      return
   end
   local ok, links, notes = M.move(ws, { [rel] = new_rel })
   if ok then
      util.notify(string.format('Moved to %s; updated %d link%s in %d note%s', new_rel, links, links == 1 and '' or 's', notes, notes == 1 and '' or 's'))
   end
   return ok and new_rel
end

-- Pick a folder and move the note there. A query that names no folder
-- offers to create it.
function M.move_prompt(ws, rel)
   rel = rel or ws:current_rel()
   if not rel or not ws.vault.files[rel] then
      util.warn('No note to move')
      return
   end
   local icons = require('tektite.icons')
   local here = util.dirname_rel(rel)
   local dirs = vim.tbl_keys(ws.vault.dirs)
   table.sort(dirs, function(a, b) return a:lower() < b:lower() end)
   table.insert(dirs, 1, '')
   local items = {}
   for _, d in ipairs(dirs) do
      if d ~= here then
         local text = d == '' and '/' or d
         items[#items + 1] = { text = text, name = d, dir = d, icon = icons.item_dir(ws.vault:path(d)) }
      end
   end
   require('tektite.picker').open({
      title = 'Move ' .. util.basename(rel) .. ' to folder',
      items = items,
      create_label = 'New folder',
      on_select = function(item) M.move_to(ws, rel, item.dir) end,
      on_create = function(query) M.move_to(ws, rel, query) end,
   })
end

function M.rename_folder_prompt(ws, dir)
   vim.ui.input({ prompt = 'Rename folder to: ', default = dir }, function(name)
      if not name or vim.trim(name) == '' or name == dir then
         return
      end
      local new_dir = util.clean_rel(vim.trim(name))
      local moves = {}
      for rel in pairs(ws.vault.files) do
         if vim.startswith(rel, dir .. '/') then
            moves[rel] = new_dir .. rel:sub(#dir + 1)
         end
      end
      local ok, links, notes = M.move(ws, moves)
      if ok then
         -- Carry the folder (and empty subfolders) over.
         for d in pairs(vim.deepcopy(ws.vault.dirs)) do
            if d == dir or vim.startswith(d, dir .. '/') then
               ws.vault.dirs[d] = nil
               local nd = new_dir .. d:sub(#dir + 1)
               ws.vault.dirs[nd] = true
               vim.fn.mkdir(ws.vault:path(nd), 'p')
            end
         end
         pcall(vim.fn.delete, ws.vault:path(dir), 'd')
         ws.vault:changed()
         util.notify(string.format('Moved folder to %s; updated %d links in %d notes', new_dir, links, notes))
      end
   end)
end

----------------------------------------------------------------------------
-- Delete
----------------------------------------------------------------------------

local function trash_option(vault)
   local o = require('tektite.config').options.trash
   if o then
      return o
   end
   return vault.app.trashOption or 'system'
end

local function system_trash(path)
   if vim.fn.executable('trash') == 1 then
      return vim.system({ 'trash', path }):wait().code == 0
   end
   if vim.fn.executable('gio') == 1 then
      return vim.system({ 'gio', 'trash', path }):wait().code == 0
   end
   if vim.fn.has('mac') == 1 then
      local script = string.format('tell application "Finder" to delete POSIX file "%s"', (path:gsub('"', '\\"')))
      return vim.system({ 'osascript', '-e', script }):wait().code == 0
   end
   return false
end

function M.delete(ws, rel)
   local vault = ws.vault
   rel = rel or ws:current_rel()
   if not rel or not vault.files[rel] then
      util.warn('No note to delete')
      return
   end
   local refs = #vault:backlinks(rel)
   local msg = 'Delete ' .. rel .. '?'
   if refs > 0 then
      msg = msg .. string.format(' (%d link%s point here)', refs, refs == 1 and '' or 's')
   end
   if vim.fn.confirm(msg, '&Delete\n&Cancel', 2) ~= 1 then
      return
   end
   local path = vault:path(rel)
   local how = trash_option(vault)
   local ok
   if how == 'system' then
      ok = system_trash(path)
      if not ok then
         how = 'local'
      end
   end
   if how == 'local' then
      local trash = vault:path('.trash')
      vim.fn.mkdir(trash, 'p')
      local dest = util.join(trash, util.basename(rel))
      local n = 1
      while util.isfile(dest) do
         dest = util.join(trash, string.format('%s %d%s', (util.basename(rel):gsub('%.[^.]+$', '')), n, rel:match('%.[^.]+$') or ''))
         n = n + 1
      end
      ok = uv.fs_rename(path, dest) ~= nil
   elseif how == 'none' then
      ok = os.remove(path) ~= nil
   end
   if not ok then
      util.warn('Could not delete ' .. rel)
      return
   end
   local buf = loaded_buf(path)
   if buf then
      require('tektite.tabs').close(ws, buf)
   end
   vault:remove_file(rel)
   util.notify('Deleted ' .. rel)
end

----------------------------------------------------------------------------
-- obsidian:// URIs
----------------------------------------------------------------------------

function M.uri(vault, rel)
   local file = rel and rel:gsub('%.md$', '') or nil
   local s = 'obsidian://open?vault=' .. util.url_encode(vault.name):gsub('/', '%%2F')
   if file then
      s = s .. '&file=' .. util.url_encode(file):gsub('/', '%%2F')
   end
   return s
end

function M.open_in_obsidian(ws)
   local rel = ws:current_rel()
   local uri = M.uri(ws.vault, rel)
   local ok = pcall(vim.ui.open, uri)
   if not ok then
      util.warn('Could not open Obsidian (' .. uri .. ')')
   end
end

function M.parse_uri(uri)
   local action, query = uri:match('^obsidian://([%w%-]+)%??(.*)$')
   if not action then
      return nil
   end
   local params = {}
   for k, v in query:gmatch('([^&=]+)=?([^&]*)') do
      params[util.url_decode(k)] = util.url_decode(v)
   end
   if action == 'vault' then
      -- obsidian://vault/<vault>/<file>
      local rest = uri:match('^obsidian://vault/(.*)$') or ''
      local v, f = rest:match('^([^/]+)/?(.*)$')
      action, params = 'open', { vault = util.url_decode(v or ''), file = f ~= '' and util.url_decode(f) or nil }
   end
   params.action = action
   return params
end

-- Handle an obsidian:// URI: open, new, search, daily.
function M.handle_uri(uri)
   local p = M.parse_uri(uri)
   if not p then
      util.warn('Not an obsidian:// URI: ' .. uri)
      return
   end
   local vaultmod = require('tektite.vault')
   local root
   if p.path then
      root = vaultmod.find_root(p.path) or util.normalize(vim.fs.dirname(p.path))
   elseif p.vault then
      for _, v in ipairs(vaultmod.known()) do
         if v.name == p.vault or vim.fs.basename(v.path) == p.vault then
            root = v.path
         end
      end
      if not root then
         util.warn('Obsidian does not know a vault named ' .. p.vault)
         return
      end
   end
   local ws = require('tektite.workspace').open(root or vaultmod.locate(nil))
   if p.action == 'open' then
      local target = p.file or (p.path and ws.vault:rel(p.path))
      if target then
         local rel = ws.vault:resolve(target)
         if rel then
            ws:open_note(rel)
         else
            util.warn('No note ' .. target)
         end
      end
   elseif p.action == 'new' then
      local name = p.file or p.name or 'Untitled'
      local rel = ws.vault:create_note(name, { content = p.content, unique = not p.overwrite, exact = p.file ~= nil })
      if rel then
         ws:open_note(rel)
      end
   elseif p.action == 'search' then
      require('tektite.actions').open_search(p.query)
   elseif p.action == 'daily' then
      require('tektite.actions').run('daily_note')
   end
end

return M
