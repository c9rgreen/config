-- tektite.bar — the powerline style of the window bars ("powerline" = true):
-- blocks joined by wedges, in the TektiteBar* groups (see tektite.hl). Each
-- function returns statusline text that ends in the fill's highlight. The
-- glyphs need a font that has them.

local M = {}

local SEP_L, SEP_R, SEP_THIN = '\u{e0b0}', '\u{e0b2}', '\u{e0b1}'

function M.enabled()
   return require('tektite.config').options.powerline
end

-- A row of tabs, the active one a block. Each item is { text = ..., active
-- = ..., click = ... }: text is already escaped, and click, if any, opens
-- a click region ('%3@v:lua.Fn@') that the item closes.
function M.tabs(items)
   local out = {}
   for i, item in ipairs(items) do
      local label = (item.click or '') .. ' ' .. item.text .. ' ' .. (item.click and '%X' or '')
      if item.active then
         if i > 1 then
            out[#out + 1] = '%#TektiteBarAStart#' .. SEP_L
         end
         out[#out + 1] = '%#TektiteBarA#' .. label .. '%#TektiteBarAEnd#' .. SEP_L
      else
         out[#out + 1] = '%#TektiteBarFill#' .. label
         local nxt = items[i + 1]
         if nxt and not nxt.active then
            out[#out + 1] = '%#TektiteBarDim#' .. SEP_THIN
         end
      end
   end
   return table.concat(out) .. '%#TektiteBarFill#'
end

-- A leading block, and after it a second one when `detail` is given.
function M.head(title, detail)
   if not detail then
      return '%#TektiteBarA# ' .. title .. ' %#TektiteBarAEnd#' .. SEP_L .. '%#TektiteBarFill#'
   end
   return '%#TektiteBarA# ' .. title .. ' %#TektiteBarASep#' .. SEP_L .. '%#TektiteBarB# ' .. detail
      .. ' %#TektiteBarBSep#' .. SEP_L .. '%#TektiteBarFill#'
end

-- A block at the right edge, to follow '%='.
function M.tail(text)
   return '%#TektiteBarBSep#' .. SEP_R .. '%#TektiteBarB# ' .. text .. ' '
end

return M
