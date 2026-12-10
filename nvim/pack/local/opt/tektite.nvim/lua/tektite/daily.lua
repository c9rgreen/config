-- tektite.daily — daily notes and templates, with Obsidian's settings.

local util = require('tektite.util')
local config = require('tektite.config')

local M = {}

local months = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' }
local days = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }

local function ordinal(n)
   local s = 'th'
   if n % 100 < 11 or n % 100 > 13 then
      s = ({ 'st', 'nd', 'rd' })[n % 10] or 'th'
   end
   return n .. s
end

-- ISO-8601 week number and week-year of a time.
local function iso_week(t)
   local d = os.date('*t', t)
   local wday = (d.wday + 5) % 7 + 1 -- Monday = 1
   local ty = os.date('*t', t + (4 - wday) * 86400)
   return math.floor((ty.yday - 1) / 7) + 1, ty.year
end

local tokens = {
   YYYY = function(d) return string.format('%04d', d.year) end,
   YY = function(d) return string.format('%02d', d.year % 100) end,
   MMMM = function(d) return months[d.month] end,
   MMM = function(d) return months[d.month]:sub(1, 3) end,
   MM = function(d) return string.format('%02d', d.month) end,
   M = function(d) return tostring(d.month) end,
   Do = function(d) return ordinal(d.day) end,
   DDDD = function(d) return string.format('%03d', d.yday) end,
   DDD = function(d) return tostring(d.yday) end,
   DD = function(d) return string.format('%02d', d.day) end,
   D = function(d) return tostring(d.day) end,
   dddd = function(d) return days[d.wday] end,
   ddd = function(d) return days[d.wday]:sub(1, 3) end,
   dd = function(d) return days[d.wday]:sub(1, 2) end,
   d = function(d) return tostring(d.wday - 1) end,
   E = function(d) return tostring((d.wday + 5) % 7 + 1) end,
   WW = function(_, t) return string.format('%02d', (iso_week(t))) end,
   W = function(_, t) return tostring((iso_week(t))) end,
   ww = function(_, t) return string.format('%02d', (iso_week(t))) end,
   w = function(_, t) return tostring((iso_week(t))) end,
   GGGG = function(_, t) return tostring(select(2, iso_week(t))) end,
   gggg = function(_, t) return tostring(select(2, iso_week(t))) end,
   Q = function(d) return tostring(math.floor((d.month - 1) / 3) + 1) end,
   HH = function(d) return string.format('%02d', d.hour) end,
   H = function(d) return tostring(d.hour) end,
   hh = function(d) return string.format('%02d', (d.hour - 1) % 12 + 1) end,
   h = function(d) return tostring((d.hour - 1) % 12 + 1) end,
   mm = function(d) return string.format('%02d', d.min) end,
   m = function(d) return tostring(d.min) end,
   ss = function(d) return string.format('%02d', d.sec) end,
   s = function(d) return tostring(d.sec) end,
   A = function(d) return d.hour < 12 and 'AM' or 'PM' end,
   a = function(d) return d.hour < 12 and 'am' or 'pm' end,
   X = function(_, t) return tostring(t) end,
}
local order = {}
for k in pairs(tokens) do
   order[#order + 1] = k
end
table.sort(order, function(a, b) return #a > #b end)

-- Format a time with a moment.js format string. [text] is literal.
function M.format(fmt, t)
   t = t or os.time()
   local d = os.date('*t', t)
   local out = {}
   local i = 1
   while i <= #fmt do
      local c = fmt:sub(i, i)
      if c == '[' then
         local close = fmt:find(']', i + 1, true)
         if close then
            out[#out + 1] = fmt:sub(i + 1, close - 1)
            i = close + 1
            goto continue
         end
      end
      for _, tok in ipairs(order) do
         if fmt:sub(i, i + #tok - 1) == tok then
            out[#out + 1] = tokens[tok](d, t)
            i = i + #tok
            goto continue
         end
      end
      out[#out + 1] = c
      i = i + 1
      ::continue::
   end
   return table.concat(out)
end

function M.settings(vault)
   local o = config.options.daily
   local s = vault.daily_settings or {}
   local folder = o.folder or s.folder or ''
   local format = o.format or s.format
   if not format or format == '' then
      format = 'YYYY-MM-DD'
   end
   local template = o.template or s.template
   return {
      folder = (folder:gsub('^/', ''):gsub('/$', '')),
      format = format,
      template = template ~= '' and template or nil,
   }
end

-- Expand {{date}}, {{time}}, {{title}} and {{date:FORMAT}} as Obsidian's
-- Templates core plugin does.
function M.expand(text, title, t)
   t = t or os.time()
   return (text:gsub('{{%s*(%w+)%s*:?%s*(.-)%s*}}', function(key, fmt)
      key = key:lower()
      if key == 'title' then
         return title
      elseif key == 'date' then
         return M.format(fmt ~= '' and fmt or 'YYYY-MM-DD', t)
      elseif key == 'time' then
         return M.format(fmt ~= '' and fmt or 'HH:mm', t)
      end
   end))
end

function M.read_template(vault, name)
   if not name then
      return nil
   end
   local rel = vault:resolve(name) or (name:match('%.md$') and name or name .. '.md')
   return util.read(vault:path(rel))
end

-- The rel of the daily note `offset` days from today, created if missing.
function M.ensure(vault, offset)
   local t = os.time() + (offset or 0) * 86400
   local s = M.settings(vault)
   local name = M.format(s.format, t)
   local rel = (s.folder ~= '' and (s.folder .. '/') or '') .. name .. '.md'
   if vault.files[rel] or util.isfile(vault:path(rel)) then
      return rel
   end
   local content = M.read_template(vault, s.template)
   content = content and M.expand(content, util.stem(rel), t) or ''
   return vault:create_note((rel:gsub('%.md$', '')), { content = content, exact = true })
end

return M
