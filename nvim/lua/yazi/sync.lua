-- yazi.sync — keep buffers in step with what Yazi does to their files.
--
-- `ya sub` prints one line per event: kind,receiver,sender,json. It reports
-- every Yazi on the machine, so only lines sent by our client ID count.
--
-- The events come after the fact. LSP's workspace/willRenameFiles is meant to
-- be sent before a rename, so the servers see it late: some still answer with
-- the edits (updated imports, say), which are then applied, and others find
-- the old file gone and answer with nothing. workspace/didRenameFiles is
-- always sent to the servers that ask for it.

local M = {}

local KINDS = 'cd,hover,rename,bulk-rename,move,trash,delete'

local function notify(msg, level)
   vim.notify('yazi: ' .. msg, level or vim.log.levels.WARN)
end

--- The path in one of Yazi's URLs. They are plain paths, except that search
--- results look like search://<keyword>:<n>:<n>//<path>.
function M.to_path(url)
   return (url:gsub('^search://[^/]*/(/.*)$', '%1'))
end

-- Resolve symlinks in a path's directory, or in as much of it as still
-- exists: Neovim and Yazi can know a file by different names (/tmp and
-- /private/tmp).
local function resolve(path)
   local dir, rest = vim.fs.dirname(path), vim.fs.basename(path)
   while dir do
      local real = vim.uv.fs_realpath(dir)
      if real then
         return vim.fs.joinpath(real, rest)
      end
      local parent = vim.fs.dirname(dir)
      if parent == dir then
         break
      end
      rest = vim.fs.joinpath(vim.fs.basename(dir), rest)
      dir = parent
   end
   return path
end

-- The part of `path` below `root`: '' for root itself, nil if outside it.
local function below(root, path)
   if path == root then
      return ''
   elseif vim.startswith(path, root .. '/') then
      return path:sub(#root + 1)
   end
end

-- File buffers at or below a path, as { buf, name, rest }.
local function buffers_at(path)
   local real, found = resolve(path), {}
   for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= '' and vim.bo[buf].buftype == '' and not name:find('^%a[%w+.-]*://') then
         local rest = below(path, name) or below(real, resolve(name))
         if rest then
            found[#found + 1] = { buf = buf, name = name, rest = rest }
         end
      end
   end
   return found
end

-- Name a buffer without leaving one behind under the old name, which setting
-- a name does (it becomes the alternate file).
local function set_name(buf, name)
   local old = vim.api.nvim_buf_get_name(buf)
   local before = {}
   for _, b in ipairs(vim.api.nvim_list_bufs()) do
      before[b] = true
   end
   vim.api.nvim_buf_set_name(buf, name)
   for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not before[b] and vim.api.nvim_buf_get_name(b) == old then
         pcall(vim.api.nvim_buf_delete, b, { force = true })
      end
   end
end

-- Reload a renamed buffer from its new file, so that :w doesn't refuse to
-- overwrite it, and the filetype and the language servers fit the new name.
-- Unsaved changes are put back afterwards.
local function reload(buf)
   local lines = vim.bo[buf].modified and vim.api.nvim_buf_get_lines(buf, 0, -1, false)
   local views = {}
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      views[win] = vim.api.nvim_win_call(win, vim.fn.winsaveview)
   end
   local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
      vim.cmd('silent keepalt edit!')
   end)
   if lines then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.bo[buf].modified = true
   end
   for win, view in pairs(views) do
      vim.api.nvim_win_call(win, function() vim.fn.winrestview(view) end)
   end
   if not ok then
      notify(err)
   end
end

-- Put another buffer in the way of a new name out of it. Its file has just
-- been overwritten or replaced; unsaved changes are the only thing left of it.
local function make_way(target, buf)
   if vim.bo[target].modified then
      return false
   end
   for _, win in ipairs(vim.fn.win_findbuf(target)) do
      vim.api.nvim_win_set_buf(win, buf)
   end
   return (pcall(vim.api.nvim_buf_delete, target, { force = true }))
end

-- Whether a server's filters for a file operation cover a rename.
local function wants(client, operation, item)
   local ops = vim.tbl_get(client, 'server_capabilities', 'workspace', 'fileOperations', operation)
   local kind = vim.fn.isdirectory(item.to) == 1 and 'folder' or 'file'
   for _, filter in ipairs(ops and ops.filters or {}) do
      local pattern = filter.pattern
      local fold = vim.tbl_get(pattern, 'options', 'ignoreCase')
      local glob = fold and pattern.glob:lower() or pattern.glob
      local path = fold and item.from:lower() or item.from
      if (not filter.scheme or filter.scheme == 'file')
         and (not pattern.matches or pattern.matches == kind)
      then
         local ok, lpeg = pcall(vim.glob.to_lpeg, glob)
         if ok and lpeg:match(path) then
            return true
         end
      end
   end
   return false
end

local function lsp_params(client, operation, items)
   local files = {}
   for _, item in ipairs(items) do
      if wants(client, operation, item) then
         files[#files + 1] = {
            oldUri = vim.uri_from_fname(item.from),
            newUri = vim.uri_from_fname(item.to),
         }
      end
   end
   return #files > 0 and { files = files } or nil
end

-- Point a workspace edit at the files' new names. The versions become null
-- (any version): they count changes to documents that have since been closed
-- and opened again.
local function retarget(edit, items)
   local function new_uri(uri)
      if not vim.startswith(uri, 'file:') then
         return uri
      end
      local path = vim.uri_to_fname(uri)
      for _, item in ipairs(items) do
         local rest = below(item.from, path)
         if rest then
            return vim.uri_from_fname(item.to .. rest)
         end
      end
      return uri
   end
   if edit.changes then
      local changes = {}
      for uri, edits in pairs(edit.changes) do
         changes[new_uri(uri)] = edits
      end
      edit.changes = changes
   end
   for _, change in ipairs(edit.documentChanges or {}) do
      if change.textDocument then
         change.textDocument.uri = new_uri(change.textDocument.uri)
         change.textDocument.version = vim.NIL
      end
   end
   return edit
end

local function request_edits(items)
   for _, client in ipairs(vim.lsp.get_clients()) do
      local params = lsp_params(client, 'willRename', items)
      if params then
         -- Scheduled, so the buffers have their new names by then even if the
         -- answer is immediate.
         client:request('workspace/willRenameFiles', params, vim.schedule_wrap(function(err, edit)
            if err or type(edit) ~= 'table' or vim.tbl_isempty(edit) then
               return
            end
            local ok, msg = pcall(vim.lsp.util.apply_workspace_edit, retarget(edit, items),
               client.offset_encoding)
            if not ok then
               return notify(('%s: could not apply its edits: %s'):format(client.name, msg))
            end
            notify(client.name .. ' updated references; the changed buffers are not saved',
               vim.log.levels.INFO)
         end))
      end
   end
end

--- Follow renamed files and directories: a list of { from, to }.
function M.renamed(items)
   -- Look everything up before touching any of it, so files that swap names
   -- don't get mixed up.
   local moves, moving = {}, {}
   for _, item in ipairs(items) do
      for _, found in ipairs(buffers_at(item.from)) do
         if not moving[found.buf] then
            moving[found.buf] = true
            found.new = item.to .. found.rest
            moves[#moves + 1] = found
         end
      end
   end

   -- Whatever goes wrong with a server, the buffers still have to follow.
   local asked, err = pcall(request_edits, items)
   if not asked then
      notify(err)
   end

   -- First detach the language servers, which closes the document under its
   -- old name, and free the names that other buffers are about to take.
   for i, move in ipairs(moves) do
      move.clients = vim.lsp.get_clients({ bufnr = move.buf })
      for _, client in ipairs(move.clients) do
         vim.lsp.buf_detach_client(move.buf, client.id)
      end
      for _, other in ipairs(moves) do
         if other ~= move and other.new == move.name then
            set_name(move.buf, ('%s.yazi-%d'):format(move.name, i))
            break
         end
      end
   end
   for _, move in ipairs(moves) do
      local target
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
         if buf ~= move.buf and vim.api.nvim_buf_get_name(buf) == move.new then
            target = buf
         end
      end
      if target and not make_way(target, move.buf) then
         -- Only reached with unsaved changes in the other buffer: keep both.
         if vim.api.nvim_buf_get_name(move.buf) ~= move.name then
            set_name(move.buf, move.name)
         end
         notify(('%s was replaced, but its buffer has unsaved changes'):format(
            vim.fn.fnamemodify(move.new, ':~:.')))
      else
         set_name(move.buf, move.new)
         if vim.api.nvim_buf_is_loaded(move.buf) then
            reload(move.buf)
         end
      end
      -- Reloading attaches the servers enabled for the filetype; bring back
      -- the ones that were started some other way.
      if vim.api.nvim_buf_is_loaded(move.buf) then
         for _, client in ipairs(move.clients) do
            if not client:is_stopped() and not vim.lsp.buf_is_attached(move.buf, client.id) then
               vim.lsp.buf_attach_client(move.buf, client.id)
            end
         end
      end
   end

   for _, client in ipairs(vim.lsp.get_clients()) do
      local params = lsp_params(client, 'didRename', items)
      if params then
         client:notify('workspace/didRenameFiles', params)
      end
   end
end

--- Close the buffers of deleted files and directories, keeping their windows.
function M.deleted(paths)
   for _, path in ipairs(paths) do
      for _, found in ipairs(buffers_at(path)) do
         if vim.uv.fs_stat(found.name) then
            -- Something has taken its place already.
         elseif vim.bo[found.buf].modified then
            notify(('%s was deleted, but its buffer has unsaved changes'):format(
               vim.fn.fnamemodify(found.name, ':~:.')))
         else
            local ok, bufremove = pcall(require, 'mini.bufremove')
            if not (ok and bufremove.wipeout(found.buf)) then
               pcall(vim.api.nvim_buf_delete, found.buf, {})
            end
         end
      end
   end
end

local function handle(kind, body, on)
   if kind == 'cd' or kind == 'hover' then
      if type(body.url) == 'string' then
         on[kind](M.to_path(body.url))
      elseif kind == 'hover' then
         on.hover(nil) -- an empty directory
      end
   elseif kind == 'trash' or kind == 'delete' then
      M.deleted(vim.tbl_map(M.to_path, body.urls or {}))
   else
      local items = {}
      local function add(from, to)
         items[#items + 1] = { from = M.to_path(from), to = M.to_path(to) }
      end
      if kind == 'rename' then
         add(body.from, body.to)
      elseif kind == 'move' then
         for _, item in ipairs(body.items or {}) do
            add(item.from, item.to)
         end
      elseif kind == 'bulk-rename' then
         for from, to in pairs(body.changes or {}) do
            add(from, to)
         end
      end
      M.renamed(items)
   end
end

local group = vim.api.nvim_create_augroup('yazi.sync', { clear = true })

--- Follow the Yazi with this client ID. `on.cd` and `on.hover` are called
--- with the path it moves to. Returns a table with stop().
function M.start(id, on)
   local proc, stopped = nil, false
   local pending = ''

   local function on_line(line)
      local kind, sender, json = line:match('^([^,]+),[^,]*,([^,]+),(.*)$')
      if sender ~= id then
         return
      end
      local ok, body = pcall(vim.json.decode, json, { luanil = { object = true } })
      if ok and type(body) == 'table' then
         local done, err = pcall(handle, kind, body, on)
         if not done then
            notify(('%s event: %s'):format(kind, err), vim.log.levels.ERROR)
         end
      end
   end

   -- ya gives up at once when no Yazi is running yet, and quits along with
   -- the Yazi that happens to host the messages, so start it again until
   -- told to stop.
   local function run()
      if stopped then
         return
      end
      pending = ''
      proc = vim.system({ 'ya', 'sub', KINDS }, {
         text = true,
         stdout = function(_, data)
            if not data then
               return
            end
            local lines = vim.split(pending .. data, '\n', { plain = true })
            pending = table.remove(lines)
            vim.schedule(function() vim.iter(lines):each(on_line) end)
         end,
      }, function()
         vim.defer_fn(run, 150)
      end)
   end
   run()

   local function kill()
      stopped = true
      if proc and not proc:is_closing() then
         proc:kill('sigterm')
      end
   end
   -- It doesn't notice Neovim going away.
   local autocmd = vim.api.nvim_create_autocmd('VimLeavePre', { group = group, callback = kill })

   return {
      -- Yazi's last events may still be on their way when it quits.
      stop = function()
         vim.defer_fn(function()
            pcall(vim.api.nvim_del_autocmd, autocmd)
            kill()
         end, 300)
      end,
   }
end

return M
