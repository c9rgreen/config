-- Rex configuration: https://www.superlogical.com/rex/docs/customize/config
-- Apply changes with `rex config reload`.

local terminal = "com.superlogical.terminal"

-- Return the working directory a terminal block last reported, or nil.
local function block_cwd(block_id)
  if not block_id then return nil end
  local r = rex.block.call(terminal, "pwd", { block_id = block_id })
  local pwd = r and r.pwd
  if not pwd or pwd == "" then return nil end
  -- Shells report a file://host/path URL; keep the decoded path.
  pwd = pwd:gsub("^file://[^/]*", "")
  return (pwd:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

-- Define an action that opens a program in a new pane to the right of the
-- focused pane, in that pane's working directory, and bind it to a key. With
-- no focused pane, the program opens in a new tab.
local function open_program(key, spec)
  rex.action{
    name = spec.name,
    title = spec.title,
    keywords = spec.keywords,
    run = function(ctx)
      local options = { command = { spec.name }, cwd = block_cwd(ctx.block_id) }
      local layout = rex.layout.block{ flavor = terminal .. ".shell", options = options }
      local _, err
      if ctx.block_id then
        _, err = rex.session.new_split{
          session_id = ctx.session_id or rex.session_id, anchor_id = ctx.block_id,
          direction = "horizontal", side = "after", focus = true, layout = layout,
        }
      else
        _, err = rex.session.new_window{ layout = layout }
      end
      if err ~= nil then error(err, 0) end
    end,
  }
  rex.bind(key, spec.name)
end

open_program("cmd+e", { name = "nvim", title = "Open Neovim", keywords = "neovim vim editor" })
open_program("cmd+y", { name = "yazi", title = "Open Yazi", keywords = "files file manager explorer" })
