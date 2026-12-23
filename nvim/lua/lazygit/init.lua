-- lazygit — lazygit in a floating window, wired up to this Neovim.
--
-- There is one lazygit per repository. ctrl-q hides its window and leaves it
-- running, so it comes back where it was; q quits it. Buffers, and Neogit's
-- status if it is open, are refreshed each time the window goes away.
--
-- Inside the float, lazygit's e (edit) opens files in the window underneath
-- instead of in a Neovim inside the float, and 8 runs :CodeDiff there on the
-- working copy, a commit or a branch. Commit messages and rebase todos still
-- open in a nested Neovim, since git waits for those.
--
-- history() and blame() open lazygit on the history of a file or of a range
-- of its lines, or on the commit that last changed a line.
--
-- How it works: lazygit gets an extra config file, layered over the user's
-- with --override-config-file, whose editor commands run remote.lua. That
-- script connects back to this Neovim through $NVIM and calls remote() below.
-- A lazygit that is already running takes history and blame requests on a
-- socket (--listen and --server).

local termfloat = require('termfloat')

local M = {}

-- Running instances by repository root: { float, sock }.
local instances = {}

local REMOTE = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, 'S').source:sub(2)), 'remote.lua')

local function notify(msg, level)
   vim.notify('lazygit: ' .. msg, level or vim.log.levels.ERROR)
end

-- What 8 reviews in each of lazygit's panels. These mirror the custom commands
-- in ~/.config/lazygit/config.yml, which start a Neovim of their own and stay
-- in effect outside the float; keep the two in step.
local REVIEWS = {
   { context = 'files', what = 'changes', args = '' },
   {
      context = 'commits,subCommits,reflogCommits',
      what = 'commit',
      args = '{{.SelectedCommit.Hash}}^ {{.SelectedCommit.Hash}}',
   },
   { context = 'localBranches', what = 'branch', args = 'HEAD...{{.SelectedLocalBranch.Name | quote}}' },
   {
      context = 'remoteBranches',
      what = 'branch',
      args = 'HEAD...{{.SelectedRemoteBranch.RemoteName | quote}}/{{.SelectedRemoteBranch.Name | quote}}',
   },
}

local function nvim_conf()
   local remote = 'nvim --clean -l "$NVIM_LAZYGIT_REMOTE" '
   -- lazygit puts these ahead of the user's own custom commands, and the
   -- first one for a key wins.
   local commands = {}
   for _, r in ipairs(REVIEWS) do
      commands[#commands + 1] = {
         key = '8',
         context = r.context,
         description = ('Review %s in this Neovim'):format(r.what),
         command = vim.trim(remote .. 'codediff ' .. r.args),
         output = 'none',
      }
   end
   local dir = vim.fs.joinpath(vim.fn.stdpath('state'), 'lazygit')
   local path = vim.fs.joinpath(dir, 'nvim.yml')
   vim.fn.mkdir(dir, 'p')
   -- JSON is valid YAML.
   vim.fn.writefile({
      vim.json.encode({
         -- lazygit quotes the names it fills in here. editAtLineAndWait is
         -- not set: its callers need an editor that blocks.
         os = {
            edit = remote .. 'edit 0 {{filename}}',
            editAtLine = remote .. 'edit {{line}} {{filename}}',
            openDirInEditor = remote .. 'edit 0 {{dir}}',
            editInTerminal = false,
         },
         customCommands = commands,
      }),
   }, path)
   return path
end

local function find_root(path)
   local root = vim.fs.root(path or 0, '.git') or vim.fn.getcwd()
   return vim.uv.fs_realpath(root) or root
end

local function refresh()
   vim.cmd('silent! checktime')
   local status = package.loaded['neogit.buffers.status']
   if status then
      pcall(function()
         local instance = status.instance()
         if instance and instance.buffer then
            instance:refresh(nil, 'lazygit')
         end
      end)
   end
end

local function start(root, args)
   -- Neovim's temp directory is private to this process and removed when it
   -- exits, so there are no stale sockets to trip over.
   local sock = vim.fn.tempname()
   local cmd = { 'lazygit', '--override-config-file', nvim_conf(), '--listen', sock }
   vim.list_extend(cmd, args or {})
   local float, err = termfloat.open({
      cmd = cmd,
      cwd = root,
      env = { NVIM_LAZYGIT_REMOTE = REMOTE, NVIM_LAZYGIT_ROOT = root },
      title = 'Lazygit: ' .. vim.fn.fnamemodify(root, ':~'),
      on_hide = refresh,
      on_exit = function(code)
         instances[root] = nil
         os.remove(sock)
         if code ~= 0 then
            notify('exited with code ' .. code, vim.log.levels.WARN)
         end
         refresh()
      end,
   })
   if not float then
      return notify(err)
   end
   instances[root] = { float = float, sock = sock }
   vim.keymap.set({ 't', 'n' }, '<C-q>', function() float:hide() end, { buffer = float.buf, desc = 'Hide lazygit' })
end

-- Send a request to a running lazygit. One that has only just started may not
-- be listening yet, so try for a second or so.
local function request(sock, args, tries)
   local cmd = vim.list_extend({ 'lazygit', '--server', sock }, args)
   vim.system(cmd, { text = true, timeout = 5000 }, vim.schedule_wrap(function(res)
      if res.code == 0 then
         return
      elseif tries > 1 then
         vim.defer_fn(function() request(sock, args, tries - 1) end, 200)
      else
         local out = vim.trim((res.stderr or '') .. (res.stdout or ''))
         notify(out ~= '' and out or 'no answer from the running lazygit')
      end
   end))
end

-- Show the repository's lazygit, starting it if needed, and have it carry out
-- args (--filter, --blame) if there are any.
local function show(root, args)
   if vim.fn.executable('lazygit') ~= 1 then
      return notify('executable not found')
   end
   local inst = instances[root]
   if not inst then
      return start(root, args)
   end
   inst.float:show()
   if args then
      request(inst.sock, args, 5)
   end
end

--- Show or hide lazygit for the current buffer's repository.
function M.toggle()
   for _, inst in pairs(instances) do
      if inst.float:visible() then
         return inst.float:hide()
      end
   end
   show(find_root())
end

-- The current buffer's file, which has to be on disk for lazygit to find it.
local function current_file()
   local path = vim.api.nvim_buf_get_name(0)
   if vim.bo.buftype ~= '' or path == '' or not vim.uv.fs_stat(path) then
      notify('not a file on disk', vim.log.levels.WARN)
      return
   end
   if not vim.fs.root(path, '.git') then
      notify('not in a git repository', vim.log.levels.WARN)
      return
   end
   return vim.uv.fs_realpath(path) or path
end

--- Commits that touched the current file, or only lines first to last of it.
function M.history(first, last)
   local file = current_file()
   if not file then
      return
   end
   local args = { '--filter', file }
   if first then
      vim.list_extend(args, { '--line-range', ('%d,%d'):format(math.min(first, last), math.max(first, last)) })
   end
   show(find_root(file), args)
end

--- The commit that last changed a line, by default the cursor's.
function M.blame(line)
   local file = current_file()
   if file then
      show(find_root(file), { '--blame', ('%s:%d'):format(file, line or vim.fn.line('.')) })
   end
end

-- Move out of a window that should keep its buffer (a sidebar, a report, a
-- terminal) to one showing a file, or to a new split if there is none.
local function leave_special_window()
   local function usable(win)
      return not vim.wo[win].winfixbuf
         and vim.bo[vim.api.nvim_win_get_buf(win)].buftype == ''
         and vim.api.nvim_win_get_config(win).focusable
   end
   if usable(0) then
      return
   end
   for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if usable(win) then
         return vim.api.nvim_set_current_win(win)
      end
   end
   vim.cmd.new()
end

local actions = {}

function actions.edit(_, line, ...)
   leave_special_window()
   for _, file in ipairs({ ... }) do
      -- Editing the file already in the window would reload it, or fail if
      -- it has unsaved changes.
      if vim.fn.bufnr('%') ~= vim.fn.bufadd(file) then
         vim.cmd.edit(vim.fn.fnameescape(file))
      end
   end
   line = tonumber(line) or 0
   if line > 0 then
      vim.cmd("normal! m'")
      vim.api.nvim_win_set_cursor(0, { math.min(line, vim.api.nvim_buf_line_count(0)), 0 })
      vim.cmd('normal! zvzz')
   end
end

function actions.codediff(cwd, ...)
   vim.cmd.CodeDiff({ args = { '-C', vim.fn.fnameescape(cwd), ... } })
end

--- Called by remote.lua from inside a float. root names the lazygit it came
--- from, cwd is where that lazygit is now. Returns at once, since lazygit
--- waits for remote.lua and the action may stop to ask something.
function M.remote(root, cwd, action, args)
   if not actions[action] then
      error('unknown action: ' .. tostring(action), 0)
   end
   vim.schedule(function()
      local inst = instances[root]
      if inst then
         inst.float:hide()
      end
      local ok, err = pcall(actions[action], cwd, unpack(args))
      if not ok then
         notify(tostring(err))
      end
   end)
end

return M
