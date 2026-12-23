-- yazi — manage files with Yazi in a floating window and open what you pick.
--
-- Enter on a file opens it in the window underneath; ctrl-s, ctrl-v and
-- ctrl-t open it in a split, a vertical split or a new tab (the same keys as
-- broot and mini.pick). With files selected, all of them are opened.
-- alt-Enter makes Yazi's directory Neovim's working directory. ctrl-f and
-- ctrl-g close Yazi and pick a file, or grep, below its directory. Opened
-- without a path, Yazi picks up where the last one in the same working
-- directory left off. Buffers follow the files that Yazi renames, moves and
-- deletes (see yazi.sync). Everything else is plain Yazi, with your own
-- configuration.
--
-- Leaving the float hides it, and opening Yazi again brings it back. There is
-- only ever one: asking for a path moves the hidden one there, and changing
-- the working directory in between starts a new one.
--
-- How it works: Yazi runs as a file chooser, which makes its `open` action
-- write the picked paths to a file and quit. The keys above note what to do
-- with them, then send `open` or `quit` with `ya emit-to`.

local M = {}

local OPEN_KEYS = { ['<C-s>'] = 'split', ['<C-v>'] = 'vsplit', ['<C-t>'] = 'tabedit' }
local DIR_KEYS = { ['<M-CR>'] = 'cd', ['<C-f>'] = 'files', ['<C-g>'] = 'grep' }

-- Where each working directory's last Yazi left off: { dir, file }.
local last = {}

-- The running Yazi: { id, handle, cwd, dir, hovered, action, sync }.
local current

local function notify(msg, level)
   vim.notify('yazi: ' .. msg, level or vim.log.levels.ERROR)
end

local function is_dir(path)
   return path ~= nil and vim.fn.isdirectory(path) == 1
end

-- A client ID has to be new every time: Yazi's message server takes a while
-- to let go of one, and messages to a reused ID are refused meanwhile.
local launches = 0
local function new_id()
   launches = launches + 1
   local sec, usec = vim.uv.gettimeofday()
   return ('%d%06d%02d'):format(sec, usec, launches % 100)
end

local function read_paths(file)
   local f = io.open(file, 'r')
   if not f then
      return {} -- not written: Yazi quit without picking anything
   end
   local content = f:read('a')
   f:close()
   os.remove(file)
   return vim.tbl_map(require('yazi.sync').to_path, vim.split(content, '\n', { trimempty = true }))
end

-- Send an action to the running Yazi.
local function emit(inst, args, on_fail)
   vim.system(vim.list_extend({ 'ya', 'emit-to', inst.id }, args), { text = true }, function(res)
      if res.code ~= 0 then
         vim.schedule(function()
            if current ~= inst then
               return -- it has quit in the meantime
            end
            inst.action = nil
            if on_fail then
               on_fail()
            else
               notify(vim.trim(res.stderr or 'could not reach Yazi'))
            end
         end)
      end
   end)
end

local function open_files(action, paths)
   for _, path in ipairs(paths) do
      -- Keep going when one file fails to open (swap prompt aborted,
      -- 'nohidden' with a modified buffer).
      local ok, err = pcall(vim.cmd[action], vim.fn.fnameescape(path))
      if not ok then
         notify(err)
      end
   end
end

local function pick(kind, dir)
   local ok, picker = pcall(require, 'mini.pick')
   if not ok then
      return notify('mini.pick is not available')
   end
   local start = kind == 'grep' and picker.builtin.grep_live or picker.builtin.files
   start(nil, { source = { cwd = dir } })
end

-- Carry out what was asked for once Yazi has quit.
local function finish(inst, paths)
   local action = inst.action or 'edit'
   if action == 'cd' or action == 'files' or action == 'grep' then
      if not is_dir(inst.dir) then
         return notify('no such directory: ' .. tostring(inst.dir))
      elseif action == 'cd' then
         vim.cmd.cd(vim.fn.fnameescape(inst.dir))
         return notify('cd ' .. vim.fn.fnamemodify(inst.dir, ':~'), vim.log.levels.INFO)
      end
      return pick(action, inst.dir)
   end
   -- As a chooser, Yazi hands over a lone directory instead of entering it.
   -- Enter it by starting again from there.
   if #paths == 1 and is_dir(paths[1]) then
      return M.open({ path = paths[1] })
   end
   open_files(action, vim.tbl_filter(function(path) return not is_dir(path) end, paths))
end

-- Whether one of Yazi's boxes (rename, confirm, search) is on the screen.
-- They are the only thing Yazi itself draws with rounded corners. A preview
-- or a border plugin can as well, which only costs the shortcut in on_enter.
local function has_box(buf)
   for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if line:find('╭', 1, true) then
         return true
      end
   end
   return false
end

-- Enter goes to Yazi as it is, since it also confirms Yazi's own prompts. On
-- a directory, though, that would end up restarting Yazi (see finish) and
-- lose its tabs and yanked files, so ask it to enter the directory instead.
local function on_enter(inst)
   inst.action = nil
   if is_dir(inst.hovered) and not has_box(inst.handle.buf) then
      emit(inst, { 'enter' })
   else
      vim.fn.chansend(inst.handle.job, '\r')
   end
end

local function set_keys(inst)
   local buf = inst.handle.buf
   local function map(lhs, rhs, desc)
      vim.keymap.set('t', lhs, rhs, { buffer = buf, nowait = true, desc = desc })
   end
   map('<CR>', function() on_enter(inst) end, 'Open file or enter directory')
   for lhs, action in pairs(OPEN_KEYS) do
      map(lhs, function()
         inst.action = action
         emit(inst, { 'open' })
      end, 'Open with :' .. action)
   end
   for lhs, action in pairs(DIR_KEYS) do
      map(lhs, function()
         inst.action = action
         emit(inst, { 'quit' })
      end, 'Quit Yazi, then ' .. action .. ' in its directory')
   end
end

local function remember(inst)
   if not is_dir(inst.dir) then
      return
   end
   local file = inst.hovered
   if file and (is_dir(file) or vim.fs.dirname(file) ~= inst.dir or not vim.uv.fs_stat(file)) then
      file = nil
   end
   last[inst.cwd] = { dir = inst.dir, file = file }
end

local function start(cwd, entry)
   local dir = is_dir(entry) and entry or vim.fs.dirname(entry)
   local chooser, cwd_file = vim.fn.tempname(), vim.fn.tempname()
   local inst = { id = new_id(), cwd = cwd, dir = dir }
   local handle, err = require('termfloat').open({
      cmd = {
         'yazi', entry,
         '--chooser-file', chooser,
         '--cwd-file', cwd_file,
         '--client-id', inst.id,
      },
      cwd = dir,
      title = 'Yazi',
      on_hide = function() vim.cmd('silent! checktime') end,
      on_exit = function(code)
         inst.sync.stop()
         -- Written on every way out but `quit --no-cwd-file` and a kill; the
         -- cd events cover those.
         inst.dir = read_paths(cwd_file)[1] or inst.dir
         local paths = read_paths(chooser)
         remember(inst)
         local replaced = current ~= inst
         if not replaced then
            current = nil
         end
         vim.cmd('silent! checktime')
         if replaced then
            return
         elseif code ~= 0 then
            return notify('exited with code ' .. code)
         end
         finish(inst, paths)
      end,
   })
   if not handle then
      return notify(err or 'failed to start')
   end
   inst.handle = handle
   inst.sync = require('yazi.sync').start(inst.id, {
      cd = function(path) inst.dir = path end,
      hover = function(path) inst.hovered = path end,
   })
   current = inst
   set_keys(inst)
end

--- opts.path: a directory to open, or a file to start on. Defaults to where
--- the last Yazi opened from this working directory left off, else the
--- working directory itself.
function M.open(opts)
   local path = opts and opts.path or ''
   for _, exe in ipairs({ 'yazi', 'ya' }) do
      if vim.fn.executable(exe) ~= 1 then
         return notify(exe .. ': executable not found')
      end
   end

   local cwd = vim.fn.getcwd()
   if path ~= '' then
      path = vim.fs.normalize(vim.fn.fnamemodify(path, ':p'), { expand_env = false })
      -- A file that isn't written yet: its directory will do.
      if not vim.uv.fs_stat(path) then
         path = vim.fs.dirname(path)
      end
      if not vim.uv.fs_stat(path) then
         path = ''
      end
   end

   local inst = current
   if inst and (path ~= '' or inst.cwd == cwd) then
      inst.handle:show()
      if path ~= '' then
         emit(inst, { is_dir(path) and 'cd' or 'reveal', path }, function()
            current = nil
            inst.handle:close()
            start(cwd, path)
         end)
      end
      return
   elseif inst then
      remember(inst)
      current = nil
      inst.handle:close()
   end

   if path == '' then
      local prev = last[cwd]
      if prev and is_dir(prev.dir) then
         path = prev.file and vim.uv.fs_stat(prev.file) and prev.file or prev.dir
      else
         path = cwd
      end
   end
   start(cwd, path)
end

return M
