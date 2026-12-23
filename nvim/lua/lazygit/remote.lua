-- Runs inside lazygit's float, as a script:
--
--   nvim --clean -l remote.lua edit <line> <file>...
--   nvim --clean -l remote.lua codediff [<revision>...]
--
-- Passes the request to the Neovim that owns the float, whose address is in
-- $NVIM, and exits nonzero with a message if that fails. See init.lua.

local function fail(msg)
   io.stderr:write('lazygit remote: ' .. msg .. '\n')
   os.exit(1)
end

local args = { unpack(arg) }
local action = table.remove(args, 1)
if not action then
   fail('no action given')
end
if action == 'edit' then
   -- lazygit names files relative to its own directory.
   for i = 2, #args do
      args[i] = vim.fs.abspath(args[i])
   end
end

local addr = vim.env.NVIM
if not addr then
   fail('$NVIM is not set')
end
local ok, chan = pcall(vim.fn.sockconnect, addr:find('^[^/]*:%d+$') and 'tcp' or 'pipe', addr, { rpc = true })
if not ok or chan == 0 then
   fail('cannot connect to ' .. addr)
end
local sent, err = pcall(
   vim.rpcrequest, chan, 'nvim_exec_lua', "require('lazygit').remote(...)",
   { vim.env.NVIM_LAZYGIT_ROOT or '', vim.uv.cwd(), action, args }
)
if not sent then
   fail(tostring(err))
end
