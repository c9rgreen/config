-- tektite.vault — vault discovery and the in-memory index.
--
-- A vault is a folder of Markdown files. Nothing is written into it except
-- the notes you create or edit; the index lives in memory and is rebuilt
-- from disk. A file watcher keeps it in step with edits made elsewhere
-- (Obsidian can stay open on the same folder).

local util = require('tektite.util')
local parse = require('tektite.parse')
local config = require('tektite.config')

local uv = vim.uv
local M = {}

local Vault = {}
Vault.__index = Vault
M.Vault = Vault

local vaults = {} -- root -> Vault

----------------------------------------------------------------------------
-- Discovery
----------------------------------------------------------------------------

-- Where Obsidian keeps its list of vaults.
local function obsidian_json()
   local candidates
   if vim.fn.has('mac') == 1 then
      candidates = { '~/Library/Application Support/obsidian/obsidian.json' }
   elseif vim.fn.has('win32') == 1 then
      candidates = { (vim.env.APPDATA or '') .. '/obsidian/obsidian.json' }
   else
      candidates = {
         (vim.env.XDG_CONFIG_HOME or '~/.config') .. '/obsidian/obsidian.json',
         '~/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json',
         '~/snap/obsidian/current/.config/obsidian/obsidian.json',
      }
   end
   for _, c in ipairs(candidates) do
      local p = vim.fn.expand(c)
      if util.isfile(p) then
         return p
      end
   end
end

-- Vaults Obsidian knows about, most recently used first:
-- { { path, name, ts, open } }.
function M.known()
   local path = obsidian_json()
   local data = path and util.read_json(path)
   local out = {}
   for _, v in pairs(data and data.vaults or {}) do
      if v.path and util.isdir(v.path) then
         out[#out + 1] = { path = util.normalize(v.path), name = vim.fs.basename(v.path), ts = v.ts or 0, open = v.open }
      end
   end
   table.sort(out, function(a, b) return a.ts > b.ts end)
   return out
end

-- The nearest folder at or above `path` that Obsidian treats as a vault.
function M.find_root(path)
   local start = util.isdir(path) and path or vim.fs.dirname(path)
   local found = vim.fs.find('.obsidian', { path = start, upward = true, type = 'directory', limit = 1 })[1]
   return found and util.normalize(vim.fs.dirname(found)) or nil
end

-- Pick the vault for a :Tektite argument. Returns root, note (a file to
-- open, or nil).
function M.locate(arg)
   if arg and arg ~= '' then
      local p = util.normalize(vim.fn.expand(arg))
      if util.isdir(p) then
         return p, nil
      end
      if util.isfile(p) or p:match('%.md$') then
         return M.find_root(p) or util.normalize(vim.fs.dirname(p)), p
      end
      -- A vault name Obsidian knows.
      for _, v in ipairs(M.known()) do
         if v.name == arg then
            return v.path, nil
         end
      end
      return nil, nil
   end
   local cwd_root = M.find_root(vim.fn.getcwd())
   if cwd_root then
      return cwd_root, nil
   end
   if config.options.vault then
      return util.normalize(vim.fn.expand(config.options.vault)), nil
   end
   local known = M.known()
   for _, v in ipairs(known) do
      if v.open then
         return v.path, nil
      end
   end
   if known[1] then
      return known[1].path, nil
   end
   return util.normalize(vim.fn.getcwd()), nil
end

----------------------------------------------------------------------------
-- Vault object
----------------------------------------------------------------------------

function M.get(root)
   root = util.normalize(root)
   local v = vaults[root]
   if not v then
      v = Vault.new(root)
      vaults[root] = v
   end
   return v
end

function M.for_path(path)
   path = util.normalize(path)
   local best
   for root, v in pairs(vaults) do
      if util.relative(root, path) and (not best or #root > #best.root) then
         best = v
      end
   end
   return best
end

function Vault.new(root)
   local self = setmetatable({}, Vault)
   self.root = root
   self.name = vim.fs.basename(root)
   self.is_obsidian = util.isdir(util.join(root, '.obsidian'))
   self.files = {} -- rel -> { rel, path, ext, mtime, ctime, note }
   self.lrel = {} -- lowercase rel -> rel
   self.names = {} -- lowercase basename (with extension) -> { rel, ... }
   self.aliases = {} -- lowercase alias -> rel
   self.version = 0
   self.indexed = false
   self:load_settings()
   self:scan()
   self:watch()
   return self
end

function Vault:load_settings()
   local dir = util.join(self.root, '.obsidian')
   self.app = util.read_json(util.join(dir, 'app.json')) or {}
   self.daily_settings = util.read_json(util.join(dir, 'daily-notes.json')) or {}
   self.templates_settings = util.read_json(util.join(dir, 'templates.json')) or {}
end

function Vault:path(rel)
   return util.join(self.root, rel)
end

function Vault:rel(path)
   return util.relative(self.root, util.normalize(path))
end

-- Ignore rules: dot-folders, configured folders, Obsidian's
-- userIgnoreFilters, and .gitignore entries outside a real vault.
function Vault:build_ignore()
   local names = {}
   for _, n in ipairs(config.options.ignore) do
      names[n] = true
   end
   local prefixes = {}
   for _, f in ipairs(self.app.userIgnoreFilters or {}) do
      prefixes[#prefixes + 1] = (f:gsub('/$', ''))
   end
   if not self.is_obsidian then
      for _, n in ipairs(config.options.ignore_non_vault) do
         names[n] = true
      end
      local gi = util.read(util.join(self.root, '.gitignore'))
      for line in (gi or ''):gmatch('[^\n]+') do
         line = vim.trim(line)
         if line ~= '' and not line:match('^#') and not line:match('^!') and not line:find('[*?%[]') then
            line = line:gsub('^/', ''):gsub('/$', '')
            if line:find('/') then
               prefixes[#prefixes + 1] = line
            else
               names[line] = true
            end
         end
      end
   end
   self.ignore_names = names
   self.ignore_prefixes = prefixes
end

function Vault:ignored(rel)
   for part in rel:gmatch('[^/]+') do
      if self.ignore_names[part] or part:sub(1, 1) == '.' then
         return true
      end
   end
   for _, p in ipairs(self.ignore_prefixes) do
      if rel == p or vim.startswith(rel, p .. '/') then
         return true
      end
   end
   return false
end

local function add_name(tbl, key, rel)
   local list = tbl[key]
   if not list then
      list = {}
      tbl[key] = list
   end
   for _, r in ipairs(list) do
      if r == rel then
         return
      end
   end
   list[#list + 1] = rel
end

local function remove_name(tbl, key, rel)
   local list = tbl[key]
   if not list then
      return
   end
   for i, r in ipairs(list) do
      if r == rel then
         table.remove(list, i)
         break
      end
   end
   if #list == 0 then
      tbl[key] = nil
   end
end

function Vault:changed()
   self.version = self.version + 1
   self._derived = nil
   vim.schedule(function()
      vim.api.nvim_exec_autocmds('User', { pattern = 'TektiteIndexChanged', modeline = false, data = { root = self.root } })
   end)
end

-- Record a file's stat in the index (without parsing it).
function Vault:add_file(rel, st)
   st = st or uv.fs_stat(self:path(rel))
   if not st or st.type ~= 'file' then
      return nil
   end
   local ext = rel:match('%.([^./]+)$')
   ext = ext and ext:lower() or ''
   local f = self.files[rel]
   if not f then
      f = { rel = rel, path = self:path(rel), ext = ext }
      self.files[rel] = f
      self.lrel[rel:lower()] = rel
      local dir = util.dirname_rel(rel)
      while dir ~= '' and self.dirs and not self.dirs[dir] do
         self.dirs[dir] = true
         dir = util.dirname_rel(dir)
      end
      add_name(self.names, util.basename(rel):lower(), rel)
   end
   f.mtime = st.mtime.sec + st.mtime.nsec / 1e9
   local bt = st.birthtime and st.birthtime.sec or 0
   f.ctime = bt > 0 and bt or st.ctime.sec
   f.size = st.size
   return f
end

function Vault:remove_file(rel)
   local f = self.files[rel]
   if not f then
      return
   end
   if f.note then
      for _, a in ipairs(f.note.aliases) do
         if self.aliases[a:lower()] == rel then
            self.aliases[a:lower()] = nil
         end
      end
   end
   self.files[rel] = nil
   self.lrel[rel:lower()] = nil
   remove_name(self.names, util.basename(rel):lower(), rel)
   self:changed()
end

-- Parse a Markdown file (or the given lines) into the index.
function Vault:index_note(rel, lines)
   local f = self.files[rel] or self:add_file(rel)
   if not f or f.ext ~= 'md' then
      return nil
   end
   if not lines then
      local text = util.read(f.path)
      if not text then
         return nil
      end
      lines = parse.split_lines(text)
   end
   local old = f.note
   if old then
      for _, a in ipairs(old.aliases) do
         if self.aliases[a:lower()] == rel then
            self.aliases[a:lower()] = nil
         end
      end
   end
   local note = parse.parse(lines)
   note.rel = rel
   note.name = util.stem(rel)
   f.note = note
   for _, a in ipairs(note.aliases) do
      self.aliases[a:lower()] = rel
   end
   return note
end

-- Walk the folder, then parse notes in time-boxed chunks so the editor
-- stays responsive on large vaults. `on_done` runs once everything is in.
function Vault:scan(on_done)
   self:build_ignore()
   self.files, self.lrel, self.names, self.aliases = {}, {}, {}, {}
   self.dirs = {} -- rel -> true, so empty folders show in the explorer
   self.indexed = false
   local pending = {}
   for name, type in vim.fs.dir(self.root, {
      depth = math.huge,
      skip = function(dir)
         return not self:ignored(dir)
      end,
   }) do
      if type == 'directory' then
         if not self:ignored(name) then
            self.dirs[name] = true
         end
      elseif type == 'file' or type == 'link' then
         if not self:ignored(name) then
            local f = self:add_file(name)
            if f and f.ext == 'md' then
               pending[#pending + 1] = name
            end
         end
      end
   end
   local i = 1
   local gen = (self._scan_gen or 0) + 1
   self._scan_gen = gen
   local function step()
      if self._scan_gen ~= gen then
         return
      end
      local start = uv.hrtime()
      while i <= #pending and (uv.hrtime() - start) < 15e6 do
         self:index_note(pending[i])
         i = i + 1
      end
      if i <= #pending then
         vim.defer_fn(step, 1)
      else
         self.indexed = true
         self:changed()
         if on_done then
            on_done()
         end
      end
   end
   -- Small vaults finish synchronously, so the first view is complete.
   step()
end

function Vault:watch()
   if self.watcher then
      self.watcher:stop()
   end
   local w = uv.new_fs_event()
   if not w then
      return
   end
   local queue = {}
   local flush = util.debounce(150, function()
      local touched = queue
      queue = {}
      local any = false
      for rel in pairs(touched) do
         if not self:ignored(rel) then
            local st = uv.fs_stat(self:path(rel))
            if st and st.type == 'file' then
               local f = self.files[rel]
               local mtime = st.mtime.sec + st.mtime.nsec / 1e9
               if not f or f.mtime ~= mtime then
                  self:add_file(rel, st)
                  if rel:match('%.md$') then
                     self:index_note(rel)
                  end
                  any = true
               end
            elseif st and st.type == 'directory' then
               -- A folder appeared (or was renamed in): pick up its files.
               if not self.dirs[rel] then
                  self.dirs[rel] = true
                  any = true
               end
               for name, type in vim.fs.dir(self:path(rel), { depth = math.huge }) do
                  local r = rel .. '/' .. name
                  if type == 'directory' and not self:ignored(r) then
                     self.dirs[r] = true
                  elseif type == 'file' and not self:ignored(r) and not self.files[r] then
                     self:add_file(r)
                     if r:match('%.md$') then
                        self:index_note(r)
                     end
                     any = true
                  end
               end
            elseif self.files[rel] then
               self:remove_file(rel)
            else
               -- A folder went away: drop everything under it.
               for d in pairs(self.dirs) do
                  if d == rel or vim.startswith(d, rel .. '/') then
                     self.dirs[d] = nil
                     any = true
                  end
               end
               for r in pairs(self.files) do
                  if vim.startswith(r, rel .. '/') then
                     self:remove_file(r)
                  end
               end
            end
         end
      end
      if any then
         self:changed()
      end
   end)
   local ok = pcall(w.start, w, self.root, { recursive = true }, function(err, filename)
      if err or not filename then
         return
      end
      queue[(filename:gsub('\\', '/'))] = true
      flush()
   end)
   if ok then
      self.watcher = w
   end
end

function Vault:close()
   if self.watcher then
      self.watcher:stop()
      self.watcher = nil
   end
   vaults[self.root] = nil
end

function Vault:refresh(on_done)
   self:load_settings()
   self:scan(on_done)
end

-- Reparse a note from its buffer after it is written.
function Vault:update_from_buffer(buf)
   local rel = self:rel(vim.api.nvim_buf_get_name(buf))
   if not rel or self:ignored(rel) then
      return
   end
   self:add_file(rel)
   self:index_note(rel, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
   self:changed()
end

----------------------------------------------------------------------------
-- Queries
----------------------------------------------------------------------------

function Vault:notes()
   local out = {}
   for rel, f in pairs(self.files) do
      if f.ext == 'md' then
         out[#out + 1] = f
      end
   end
   return out
end

function Vault:note(rel)
   local f = self.files[rel]
   return f and f.note
end

local function has_ext(s)
   return s:match('%.[%w]+$') ~= nil and not s:match('%.md$')
end

-- Resolve a link target the way Obsidian does: an exact path from the vault
-- root, a path relative to the linking note, then the note with that file
-- name (nearest to the linking note when several share it), then an alias.
-- Returns the target's rel, or nil when unresolved.
function Vault:resolve(target, from_rel)
   if not target then
      return nil
   end
   target = vim.trim(target):gsub('\\', '/'):gsub('^%./', '')
   if target == '' then
      return from_rel
   end
   local lower = target:lower():gsub('^/', '')
   local candidates = { lower }
   if not lower:match('%.md$') then
      table.insert(candidates, 1, lower .. '.md')
   end
   if from_rel then
      local dir = util.dirname_rel(from_rel)
      for _, c in ipairs(candidates) do
         local joined = util.clean_rel(dir ~= '' and (dir .. '/' .. c) or c):lower()
         if self.lrel[joined] then
            return self.lrel[joined]
         end
      end
   end
   for _, c in ipairs(candidates) do
      if self.lrel[c] then
         return self.lrel[c]
      end
   end
   for _, c in ipairs(candidates) do
      local base = c:match('[^/]+$')
      local list = self.names[base]
      if list then
         local matches = {}
         for _, rel in ipairs(list) do
            local lr = rel:lower()
            if not c:find('/') or lr == c or vim.endswith(lr, '/' .. c) then
               matches[#matches + 1] = rel
            end
         end
         if #matches == 1 then
            return matches[1]
         elseif #matches > 1 then
            local dir = from_rel and util.dirname_rel(from_rel) or ''
            table.sort(matches, function(a, b)
               local sa = util.dirname_rel(a) == dir
               local sb = util.dirname_rel(b) == dir
               if sa ~= sb then
                  return sa
               end
               if #a ~= #b then
                  return #a < #b
               end
               return a < b
            end)
            return matches[1]
         end
      end
   end
   if not has_ext(lower) and self.aliases[lower] then
      return self.aliases[lower]
   end
   return nil
end

-- The text to put in [[...]] to reach `rel`: the bare name when it is
-- unique in the vault, else the path from the root (no .md).
function Vault:link_text(rel)
   local base = util.basename(rel):lower()
   local text = rel:gsub('%.md$', '')
   if #(self.names[base] or {}) <= 1 then
      text = util.stem(rel)
      if not rel:match('%.md$') then
         text = util.basename(rel)
      end
   end
   return text
end

-- Backlinks, unresolved targets and tags, cached per index version.
function Vault:derived()
   if self._derived and self._derived.version == self.version then
      return self._derived
   end
   local incoming = {} -- rel -> { { from, lnum, link } }
   local outgoing = {} -- rel -> { { to = rel|nil, target, lnum, link } }
   local unresolved = {} -- lower target -> { label, from = { rel = true } }
   local tags = {} -- tag -> { count, notes = { rel = count } }
   for rel, f in pairs(self.files) do
      local note = f.note
      if note then
         local out = {}
         for _, l in ipairs(note.links) do
            local to = self:resolve(l.target, rel)
            if l.target == '' then
               to = nil -- [[#heading]] stays in the note
            end
            out[#out + 1] = { to = to, target = l.target, lnum = l.lnum, link = l }
            if to and to ~= rel then
               incoming[to] = incoming[to] or {}
               table.insert(incoming[to], { from = rel, lnum = l.lnum, link = l })
            elseif not to and l.target ~= '' then
               local key = l.target:lower()
               local u = unresolved[key] or { label = l.target, from = {} }
               u.from[rel] = true
               unresolved[key] = u
            end
         end
         outgoing[rel] = out
         for _, t in ipairs(note.tags) do
            local entry = tags[t.tag] or { count = 0, notes = {} }
            entry.count = entry.count + 1
            entry.notes[rel] = (entry.notes[rel] or 0) + 1
            tags[t.tag] = entry
         end
      end
   end
   self._derived = { version = self.version, incoming = incoming, outgoing = outgoing, unresolved = unresolved, tags = tags }
   return self._derived
end

function Vault:backlinks(rel)
   return self:derived().incoming[rel] or {}
end

----------------------------------------------------------------------------
-- Creating notes
----------------------------------------------------------------------------

-- Folder (rel) where a new note goes, following Obsidian's newFileLocation.
function Vault:new_note_folder(current_rel)
   local loc = config.options.new_note_location
   if not loc then
      local app_loc = self.app.newFileLocation
      if app_loc == 'current' then
         loc = 'current'
      elseif app_loc == 'folder' then
         loc = self.app.newFileFolderPath or ''
      else
         loc = 'root'
      end
   end
   if loc == 'root' then
      return ''
   elseif loc == 'current' then
      return current_rel and util.dirname_rel(current_rel) or ''
   end
   return (loc:gsub('^/', ''):gsub('/$', ''))
end

-- A rel path for a new note named `name` that does not exist yet.
function Vault:unique_rel(folder, name)
   local base = folder ~= '' and (folder .. '/' .. name) or name
   local rel = base .. '.md'
   local n = 1
   while self.lrel[rel:lower()] or util.isfile(self:path(rel)) do
      rel = string.format('%s %d.md', base, n)
      n = n + 1
   end
   return rel
end

-- Create a note (if missing) and return its rel. `name` may contain a
-- folder path; otherwise the new-note location applies.
function Vault:create_note(name, opts)
   opts = opts or {}
   name = name:gsub('%.md$', ''):gsub('[\\:*?"<>|]', '')
   local rel
   if opts.exact or name:find('/') then
      rel = util.clean_rel(name) .. '.md'
   else
      rel = util.clean_rel(util.join(self:new_note_folder(opts.from), name)) .. '.md'
      rel = rel:gsub('^/', '')
   end
   if opts.unique then
      rel = self:unique_rel(util.dirname_rel(rel), util.stem(rel))
   end
   local path = self:path(rel)
   if not util.isfile(path) then
      local ok, err = util.write(path, opts.content or '')
      if not ok then
         util.warn('Could not create ' .. rel .. ': ' .. tostring(err))
         return nil
      end
   end
   self:add_file(rel)
   self:index_note(rel)
   self:changed()
   return rel
end

-- Vault-relative path of the Templates folder, if the core plugin is set up.
function Vault:templates_folder()
   local f = self.templates_settings.folder
   return f and f ~= '' and (f:gsub('^/', ''):gsub('/$', '')) or nil
end

return M
