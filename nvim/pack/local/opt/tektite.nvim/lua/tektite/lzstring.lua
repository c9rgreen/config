-- tektite.lzstring — LZ-String's decompressFromBase64, which the Obsidian
-- Excalidraw plugin uses for the drawing data in *.excalidraw.md files.
-- Pure Lua (LuaJIT's bit library), so it is safe in fast callbacks.

local bit = require('bit')

local M = {}

local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/='
local rev = {}
for i = 1, #B64 do
   rev[B64:byte(i)] = i - 1
end

-- One code point as UTF-8.
local function utf8_char(c)
   if c < 0x80 then
      return string.char(c)
   elseif c < 0x800 then
      return string.char(0xC0 + bit.rshift(c, 6), 0x80 + bit.band(c, 0x3F))
   elseif c < 0x10000 then
      return string.char(
         0xE0 + bit.rshift(c, 12),
         0x80 + bit.band(bit.rshift(c, 6), 0x3F),
         0x80 + bit.band(c, 0x3F)
      )
   end
   return string.char(
      0xF0 + bit.rshift(c, 18),
      0x80 + bit.band(bit.rshift(c, 12), 0x3F),
      0x80 + bit.band(bit.rshift(c, 6), 0x3F),
      0x80 + bit.band(c, 0x3F)
   )
end

-- UTF-16 code units to a UTF-8 string; a lone surrogate becomes U+FFFD.
local function utf16_to_utf8(units)
   local out, n, i = {}, 0, 1
   while i <= #units do
      local c = units[i]
      if c >= 0xD800 and c <= 0xDBFF then
         local lo = units[i + 1]
         if lo and lo >= 0xDC00 and lo <= 0xDFFF then
            c = 0x10000 + bit.lshift(c - 0xD800, 10) + (lo - 0xDC00)
            i = i + 1
         else
            c = 0xFFFD
         end
      elseif c >= 0xDC00 and c <= 0xDFFF then
         c = 0xFFFD
      end
      n = n + 1
      out[n] = utf8_char(c)
      i = i + 1
   end
   return table.concat(out)
end

-- A copy of `t` with `v` appended. Entries can be long, so no unpack().
local function extend(t, v)
   local out = {}
   for i = 1, #t do
      out[i] = t[i]
   end
   out[#t + 1] = v
   return out
end

-- Decompress LZString.compressToBase64 output. Whitespace in the input is
-- ignored (the plugin wraps it in lines). Returns the string, or nil when
-- the data is malformed.
function M.decompress_base64(input)
   input = input:gsub('%s', '')
   if input == '' then
      return nil
   end
   local len = #input
   local pos, val, position = 2, rev[input:byte(1)] or 0, 32
   local function bits(n)
      local r, power = 0, 1
      for _ = 1, n do
         local set = bit.band(val, position) ~= 0
         position = bit.rshift(position, 1)
         if position == 0 then
            position = 32
            val = rev[input:byte(pos) or 61] or 0
            pos = pos + 1
         end
         if set then
            r = r + power
         end
         power = power * 2
      end
      return r
   end

   local dict = {}
   local enlarge, size, nbits = 4, 4, 3
   local first = bits(2)
   if first == 2 then
      return ''
   end
   local w = { bits(first == 0 and 8 or 16) }
   dict[3] = w
   local out = { w[1] }
   while true do
      if pos > len + 1 then
         return nil
      end
      local c = bits(nbits)
      if c == 2 then
         break
      end
      if c == 0 or c == 1 then
         dict[size] = { bits(c == 0 and 8 or 16) }
         c = size
         size = size + 1
         enlarge = enlarge - 1
      end
      if enlarge == 0 then
         enlarge = bit.lshift(1, nbits)
         nbits = nbits + 1
      end
      local entry
      if dict[c] then
         entry = dict[c]
      elseif c == size then
         entry = extend(w, w[1])
      else
         return nil
      end
      for _, u in ipairs(entry) do
         out[#out + 1] = u
      end
      dict[size] = extend(w, entry[1])
      size = size + 1
      enlarge = enlarge - 1
      w = entry
      if enlarge == 0 then
         enlarge = bit.lshift(1, nbits)
         nbits = nbits + 1
      end
   end
   return utf16_to_utf8(out)
end

return M
