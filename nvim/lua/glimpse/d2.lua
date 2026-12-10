-- Render D2 sources to PNG with the d2 CLI, cached on disk by content+options
-- hash so a diagram is only rendered once per edit.

local M = {}

local cache_dir = vim.fs.joinpath(vim.fn.stdpath('cache'), 'glimpse')

-- Failed renders (e.g. syntax errors mid-edit) are remembered in memory so
-- every rescan doesn't relaunch a doomed d2 run.
local failures = {}
local pending = {}

function M.clear_failures()
   failures = {}
end

-- Render options for the current colors. d2 writes opaque PNGs, so the
-- diagram is given the editor's background to blend in.
function M.opts(config)
   local theme = config.theme
   if theme == 'auto' then
      theme = vim.o.background == 'dark' and '200' or '0'
   end
   local bg = vim.api.nvim_get_hl(0, { name = 'Normal' }).bg
   return {
      cmd = config.cmd,
      theme = tostring(theme),
      scale = config.scale,
      pad = config.pad,
      bg = bg and ('#%06x'):format(bg) or nil,
   }
end

function M.key(src, opts)
   return vim.fn.sha256(table.concat({ opts.theme, opts.bg or '', opts.scale, opts.pad, src }, '\0'))
end

-- cb(png_path|nil, err|nil) — called from the d2 exit callback (fast path
-- for cache hits calls it synchronously).
function M.render(key, src, opts, cb)
   local out = vim.fs.joinpath(cache_dir, 'd2-' .. key .. '.png')
   if vim.uv.fs_stat(out) then
      return cb(out)
   end
   if failures[key] then
      return cb(nil, failures[key])
   end
   if vim.fn.executable(opts.cmd) ~= 1 then
      return cb(nil, ('%s not found (brew install d2)'):format(opts.cmd))
   end
   if pending[key] then
      table.insert(pending[key], cb)
      return
   end
   pending[key] = { cb }

   vim.fn.mkdir(cache_dir, 'p')
   -- The background goes first, on the source's first line: the diagram's own
   -- style.fill still wins, and line numbers in errors stay true.
   local stdin = opts.bg and ('style.fill: "%s"; %s'):format(opts.bg, src) or src

   vim.system({
      opts.cmd,
      '--theme', opts.theme,
      '--scale', tostring(opts.scale),
      '--pad', tostring(opts.pad),
      '--stdout-format', 'png',
      '-', out,
   }, { text = true, stdin = stdin }, function(res)
      local cbs = pending[key]
      pending[key] = nil
      local png, err
      if res.code == 0 and vim.uv.fs_stat(out) then
         png = out
      else
         local msg = vim.trim((res.stderr and res.stderr ~= '') and res.stderr or (res.stdout or ''))
         -- Keep the first error, as "line N: message" where d2 gives a position
         local line, text = msg:match('%-:(%d+):%d+:%s*([^\n]*)')
         msg = line and ('line %s: %s'):format(line, text) or (msg:match('[^\n]+') or '')
         err = msg ~= '' and msg:sub(1, 160) or ('d2 exited with code ' .. res.code)
         failures[key] = err
      end
      for _, callback in ipairs(cbs) do
         callback(png, err)
      end
   end)
end

return M
