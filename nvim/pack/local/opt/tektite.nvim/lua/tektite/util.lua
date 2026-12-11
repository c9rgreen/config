-- tektite.util — paths, files and JSON.

local M = {}

local uv = vim.uv

function M.notify(msg, level)
   vim.notify(msg, level or vim.log.levels.INFO, { title = 'tektite' })
end

function M.warn(msg)
   M.notify(msg, vim.log.levels.WARN)
end

-- Absolute path with symlinks resolved (Neovim names buffers by their real
-- path, e.g. /private/var/... for /var/... on macOS). For a path that does
-- not exist yet, the nearest existing parent is resolved.
function M.normalize(path)
   path = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'))
   if #path > 1 then
      path = path:gsub('/$', '')
   end
   local real = uv.fs_realpath(path)
   if real then
      return real
   end
   local parent, tail = path:match('^(.*)/([^/]+)$')
   if parent and parent ~= '' and parent ~= path then
      return M.normalize(parent) .. '/' .. tail
   end
   return path
end

function M.join(...)
   return vim.fs.joinpath(...)
end

function M.isdir(path)
   local st = uv.fs_stat(path)
   return st ~= nil and st.type == 'directory'
end

function M.isfile(path)
   local st = uv.fs_stat(path)
   return st ~= nil and st.type == 'file'
end

function M.read(path)
   local f = io.open(path, 'rb')
   if not f then
      return nil
   end
   local data = f:read('*a')
   f:close()
   return data
end

function M.write(path, data)
   vim.fn.mkdir(vim.fs.dirname(path), 'p')
   local f, err = io.open(path, 'wb')
   if not f then
      return nil, err
   end
   f:write(data)
   f:close()
   return true
end

function M.read_json(path)
   local data = M.read(path)
   if not data or data == '' then
      return nil
   end
   local ok, decoded = pcall(vim.json.decode, data, { luanil = { object = true, array = true } })
   return ok and decoded or nil
end

function M.write_json(path, value)
   return M.write(path, vim.json.encode(value))
end

-- Path of `path` relative to `root`, or nil when it is outside.
function M.relative(root, path)
   if path == root then
      return ''
   end
   if vim.startswith(path, root .. '/') then
      return path:sub(#root + 2)
   end
   return nil
end

-- Collapse ./ and ../ segments of a relative path.
function M.clean_rel(rel)
   local parts = {}
   for part in rel:gmatch('[^/]+') do
      if part == '..' then
         table.remove(parts)
      elseif part ~= '.' then
         parts[#parts + 1] = part
      end
   end
   return table.concat(parts, '/')
end

function M.dirname_rel(rel)
   return rel:match('^(.*)/[^/]*$') or ''
end

function M.basename(rel)
   return rel:match('[^/]+$') or rel
end

-- Note name: basename without the .md extension.
function M.stem(rel)
   return (M.basename(rel):gsub('%.md$', ''))
end

-- A + stays a +, as in Obsidian: file names may contain one.
function M.url_decode(s)
   return (s:gsub('%%(%x%x)', function(h)
      return string.char(tonumber(h, 16))
   end))
end

function M.url_encode(s)
   return (s:gsub('[^%w%-%._~/]', function(c)
      return string.format('%%%02X', c:byte())
   end))
end

function M.debounce(ms, fn)
   local timer = assert(uv.new_timer())
   return function(...)
      local args = { ... }
      timer:stop()
      timer:start(ms, 0, vim.schedule_wrap(function()
         fn(unpack(args))
      end))
   end
end

-- Display width of a string.
function M.width(s)
   return vim.api.nvim_strwidth(s)
end

-- Truncate a string to at most `w` display cells.
function M.truncate(s, w)
   if M.width(s) <= w then
      return s
   end
   if w <= 1 then
      return '…'
   end
   local out, used = {}, 0
   for ch in s:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
      local cw = M.width(ch)
      if used + cw > w - 1 then
         break
      end
      out[#out + 1] = ch
      used = used + cw
   end
   return table.concat(out) .. '…'
end

return M
