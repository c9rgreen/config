-- tektite.excalidraw — previews of Obsidian Excalidraw drawings
-- (*.excalidraw.md). Drawings are decoded here and rendered to PNG with
-- @excalidraw/cli; glimpse (an image plugin) draws them, through a provider
-- that hands it ![[drawing.excalidraw]] embeds and, in reading mode, the
-- drawing file itself.
--
-- PNGs are cached by the hash of the drawing block plus theme, so the editor
-- (a later step) can write previews to the same place on save.

local config = require('tektite.config')
local parse = require('tektite.parse')

local M = {}

M.cache_dir = vim.fs.joinpath(vim.fn.stdpath('cache'), 'tektite', 'excalidraw')

-- Part of the cache key: bump it when the render options below change.
local RENDER_VERSION = 2
-- Large enough to stay sharp in a full-screen window.
local SCALE, MAX_PX = 2, 2560

local infos = {} -- path -> { stamp, hash, block, compressed }
local failures = {} -- cache key -> error text
local pending = {} -- cache key -> callbacks
local refs = {} -- buf -> { [path] = hash } drawings shown in that buffer
local pruned = false

----------------------------------------------------------------------------
-- Drawing files
----------------------------------------------------------------------------

-- Whether a file is an Excalidraw drawing: by name, or by the plugin's
-- frontmatter key.
function M.is_drawing(lines, name)
   if name and name:lower():match('%.excalidraw%.md$') then
      return true
   end
   if lines[1] and lines[1]:match('^%-%-%-%s*$') then
      for i = 2, math.min(#lines, 50) do
         if lines[i]:match('^%-%-%-%s*$') then
            break
         end
         if lines[i]:match('^excalidraw%-plugin:') then
            return true
         end
      end
   end
   return false
end

-- The 0-based row a drawing file's preview hangs below: the plugin's
-- "Switch to EXCALIDRAW VIEW" banner, else the "# Excalidraw Data" heading,
-- else the first line after the frontmatter.
function M.anchor(lines)
   local heading
   for i, l in ipairs(lines) do
      if l:match('^==⚠') then
         return i - 1
      end
      if not heading and l:match('^#%s+Excalidraw Data%s*$') then
         heading = i - 1
      end
   end
   if heading then
      return heading
   end
   local fm_end = 0
   parse.walk(lines, function(lnum, _, kind)
      if kind == 'frontmatter' then
         fm_end = lnum
      end
   end)
   return math.max(0, math.min(fm_end, #lines - 1))
end

-- The drawing data in a file's text: the block's text and whether it is
-- compressed, or nil.
function M.block(text)
   local body = text:match('```compressed%-json\r?\n(.-)\r?\n```')
   if body then
      return body, true
   end
   body = text:match('##%s+Drawing%s*\r?\n```json\r?\n(.-)\r?\n```')
   if body then
      return body, false
   end
end

-- The scene JSON string of a drawing block, or nil and an error.
function M.scene_json(block, compressed)
   if not compressed then
      return block
   end
   local json = require('tektite.lzstring').decompress_base64(block)
   if not json or json == '' then
      return nil, 'cannot decode the drawing data'
   end
   return json
end

-- Stat, read and hash a drawing file, memoized by mtime and size. Returns
-- { hash, block, compressed }, or nil when it holds no drawing data.
function M.info(path)
   local st = vim.uv.fs_stat(path)
   if not st then
      infos[path] = nil
      return nil
   end
   local stamp = ('%d.%d:%d'):format(st.mtime.sec, st.mtime.nsec, st.size)
   local info = infos[path]
   if info and info.stamp == stamp then
      return info.hash and info or nil
   end
   info = { stamp = stamp }
   infos[path] = info
   local f = io.open(path, 'rb')
   if not f then
      return nil
   end
   local text = f:read('*a')
   f:close()
   local block, compressed = M.block(text)
   if not block then
      return nil
   end
   info.block, info.compressed = block, compressed
   info.hash = vim.fn.sha256(block)
   return info
end

----------------------------------------------------------------------------
-- Rendering
----------------------------------------------------------------------------

function M.theme()
   local t = config.options.excalidraw.theme
   if t == 'light' or t == 'dark' then
      return t
   end
   return vim.o.background == 'dark' and 'dark' or 'light'
end

-- The cached PNG for a drawing hash and theme.
function M.png_path(hash, theme)
   return vim.fs.joinpath(M.cache_dir, ('%s-%s-v%d.png'):format(hash, theme, RENDER_VERSION))
end

-- Delete cached PNGs untouched for 30 days: every edit strands the
-- previous one.
local function prune()
   if pruned then
      return
   end
   pruned = true
   vim.defer_fn(function()
      if not vim.uv.fs_stat(M.cache_dir) then
         return
      end
      local cutoff = os.time() - 30 * 86400
      for name in vim.fs.dir(M.cache_dir) do
         local p = vim.fs.joinpath(M.cache_dir, name)
         local st = vim.uv.fs_stat(p)
         if st and st.mtime.sec < cutoff then
            vim.uv.fs_unlink(p)
         end
      end
   end, 2000)
end

local function notice(text)
   return { text = text, hl = 'TektiteExcalidraw' }
end

-- Whether a scene has anything to draw.
local function has_elements(scene)
   for _, e in ipairs(scene.elements or {}) do
      if not e.isDeleted then
         return true
      end
   end
   return false
end

-- Render a drawing file to PNG. cb(png, err, density): err is a string for
-- failures, or { text, hl } for notices such as an empty drawing. Cache hits
-- call cb at once; renders call it from the CLI's exit callback.
function M.render(path, theme, cb)
   local info = M.info(path)
   if not info then
      return cb(nil, 'no drawing data in ' .. vim.fs.basename(path))
   end
   local out = M.png_path(info.hash, theme)
   if vim.uv.fs_stat(out) then
      return cb(out, nil, 1)
   end
   local key = info.hash .. ':' .. theme
   if failures[key] then
      return cb(nil, failures[key])
   end
   if pending[key] then
      table.insert(pending[key], cb)
      return
   end
   local json, err = M.scene_json(info.block, info.compressed)
   local ok, scene = false, nil
   if json then
      ok, scene = pcall(vim.json.decode, json, { luanil = { object = true, array = true } })
   end
   if not ok or type(scene) ~= 'table' then
      failures[key] = err or 'cannot read the drawing data'
      return cb(nil, failures[key])
   end
   if not has_elements(scene) then
      failures[key] = notice('◇ empty drawing')
      return cb(nil, failures[key])
   end
   local cli = config.options.excalidraw.cli
   if vim.fn.executable(cli) ~= 1 then
      return cb(nil, notice('◇ Excalidraw drawing (install @excalidraw/cli to preview it)'))
   end

   pending[key] = { cb }
   vim.fn.mkdir(M.cache_dir, 'p')
   prune()
   -- Write beside the target and rename, so a half-written PNG is never seen.
   local tmp = out .. '.' .. vim.uv.os_getpid() .. '.tmp'
   vim.system({
      cli, 'render', '-',
      '--out', tmp,
      '--theme', theme,
      '--transparent',
      '--scale', tostring(SCALE),
      '--max-width', tostring(MAX_PX),
      '--max-height', tostring(MAX_PX),
      '--fonts-url', 'none',
   }, { stdin = json, text = true }, function(res)
      local cbs = pending[key]
      pending[key] = nil
      local png, msg
      if res.code == 0 and vim.uv.fs_stat(tmp) and vim.uv.fs_rename(tmp, out) then
         png = out
      else
         vim.uv.fs_unlink(tmp)
         local text = vim.trim((res.stderr and res.stderr ~= '') and res.stderr or (res.stdout or ''))
         msg = text:match('[^\n]*[Ee]rror[^\n]*') or text:match('[^\n]+') or ''
         msg = msg ~= '' and msg:sub(1, 160) or ('excalidraw exited with code ' .. res.code)
         failures[key] = msg
      end
      for _, f in ipairs(cbs) do
         f(png, msg, 1)
      end
   end)
end

----------------------------------------------------------------------------
-- glimpse provider
----------------------------------------------------------------------------

local function is_drawing_link(target)
   local t = target:lower()
   return t:match('%.excalidraw$') or t:match('%.excalidraw%.md$')
end

-- An embed's |size: "300" or "300x200" (pixels).
local function embed_width(alias)
   local w = alias and alias:match('^%s*(%d+)%s*x?%d*%s*$')
   return w and tonumber(w) or nil
end

-- The text area of the smallest window showing `buf`, in cells.
local function window_box(buf)
   local rows, cols
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      local info = vim.fn.getwininfo(win)[1]
      if info then
         rows = math.min(rows or math.huge, info.height)
         cols = math.min(cols or math.huge, info.width - info.textoff)
      end
   end
   return rows or (vim.o.lines - 2), cols or vim.o.columns
end

-- `spare` rows of the window are left over: the drawing file keeps its
-- label line, an embed its link line and a line of context.
local function item(buf, path, row, spare, width)
   local info = M.info(path)
   local theme = M.theme()
   refs[buf][path] = info and info.hash or false
   local opts = config.options.excalidraw
   local rows, cols = window_box(buf)
   return {
      key = 'excalidraw:' .. (info and info.hash or path) .. ':' .. theme,
      row = row,
      loading = '· rendering drawing…',
      max_width = opts.max_width or cols,
      max_height = opts.max_height or math.max(4, rows - spare),
      width_px = width,
      render = function(cb)
         M.render(path, theme, cb)
      end,
   }
end

-- Images for glimpse to draw in `buf`: the drawing itself in a drawing
-- file's reading mode, else the note's drawing embeds (outside code and
-- %% comments).
function M.items(buf, lines)
   refs[buf] = {}
   if not config.options.excalidraw.enabled or not vim.b[buf].tektite_root then
      return {}
   end
   local name = vim.api.nvim_buf_get_name(buf)
   local vault = require('tektite.vault').for_path(name)
   if not vault then
      return {}
   end
   lines = lines or vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   if M.is_drawing(lines, name) then
      -- Tracked in editing mode too, so a change on disk reloads it.
      local info = M.info(name)
      refs[buf][name] = info and info.hash or false
      if vim.b[buf].tektite_mode ~= 'reading' then
         return {}
      end
      return { item(buf, name, M.anchor(lines), 1) }
   end
   local out = {}
   local from_rel = vault:rel(name)
   local comment = false
   parse.walk(lines, function(lnum, line, kind)
      if kind ~= 'text' then
         return
      end
      local was = comment
      local spans
      spans, comment = parse.comment_spans(line, was)
      if #spans > 0 then
         line = parse.blank(line, spans)
      end
      for _, l in ipairs(parse.line_links(line)) do
         if l.embed and l.target ~= '' and is_drawing_link(l.target) then
            local rel = vault:resolve(l.target, from_rel)
            if rel and rel:lower():match('%.excalidraw%.md$') then
               out[#out + 1] = item(buf, vault:path(rel), lnum - 1, 2, embed_width(l.alias))
            end
         end
      end
   end)
   if #out > 0 then
      prune()
   end
   return out
end

local function glimpse()
   local ok, g = pcall(require, 'glimpse')
   if ok and type(g) == 'table' and g.register_provider then
      return g
   end
end

-- Redraw a buffer's images, e.g. after its mode changed.
function M.redraw(buf)
   local g = glimpse()
   if g and vim.api.nvim_buf_is_valid(buf) then
      g.render(buf)
   end
end

-- A drawing file changed on disk: reload buffers showing it and redraw
-- those whose drawings changed.
local function on_index_changed()
   for buf, shown in pairs(refs) do
      if not vim.api.nvim_buf_is_valid(buf) then
         refs[buf] = nil
      else
         for path, hash in pairs(shown) do
            local info = M.info(path)
            if (info and info.hash or false) ~= hash then
               if vim.api.nvim_buf_get_name(buf) == path and not vim.bo[buf].modified then
                  vim.cmd('silent! checktime ' .. buf)
               end
               M.redraw(buf)
               break
            end
         end
      end
   end
end

-- Hand glimpse the provider, when it is installed.
function M.setup()
   local g = glimpse()
   if not g then
      return
   end
   g.register_provider('tektite.excalidraw', function(buf, lines)
      return M.items(buf, lines)
   end)
   vim.api.nvim_create_autocmd('User', {
      group = vim.api.nvim_create_augroup('tektite.excalidraw', { clear = true }),
      pattern = 'TektiteIndexChanged',
      callback = on_index_changed,
   })
end

-- Whether glimpse is there to draw previews.
function M.has_glimpse()
   return glimpse() ~= nil
end

return M
