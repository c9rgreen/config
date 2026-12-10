-- tektite.parse — the Obsidian Markdown dialect, line by line.
--
-- parse(lines) returns { links, tags, headings, aliases, frontmatter_end,
-- words }. Links, tags and headings in fenced code blocks, inline code and
-- frontmatter (other than its tags and aliases) are skipped.

local M = {}

-- Blank out inline code spans so links and tags inside them are not seen.
-- Keeps the line length so columns stay correct.
local function strip_code(line)
   return (line:gsub('(`+)(.-)%1', function(ticks, body)
      return string.rep(' ', #ticks * 2 + #body)
   end))
end
M.strip_code = strip_code

local function trim(s)
   return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function unquote(s)
   s = trim(s)
   return s:match('^"(.*)"$') or s:match("^'(.*)'$") or s
end

-- Values of a YAML key in the forms Obsidian writes: an inline list
-- [a, b], a comma-separated scalar, or a block list of "- a" lines.
local function yaml_list(fm, key_names)
   local out = {}
   local i = 1
   while i <= #fm do
      local line = fm[i]
      local key, rest = line:match('^([%w_%-]+):%s*(.-)%s*$')
      if key and key_names[key:lower()] then
         if rest:match('^%[') then
            for item in rest:gsub('^%[', ''):gsub('%]$', ''):gmatch('[^,]+') do
               item = unquote(item)
               if item ~= '' then
                  out[#out + 1] = item
               end
            end
         elseif rest ~= '' then
            for item in rest:gmatch('[^,]+') do
               item = unquote(item)
               if item ~= '' then
                  out[#out + 1] = item
               end
            end
         else
            local j = i + 1
            while j <= #fm do
               local item = fm[j]:match('^%s*%-%s+(.-)%s*$')
               if not item then
                  break
               end
               item = unquote(item)
               if item ~= '' then
                  out[#out + 1] = item
               end
               j = j + 1
            end
            i = j - 1
         end
      end
      i = i + 1
   end
   return out
end

-- Split a wikilink body "target#heading|alias" into its parts.
function M.split_wikilink(inner)
   local target, alias = inner:match('^(.-)|(.*)$')
   target = target or inner
   local heading = nil
   local t, h = target:match('^(.-)#(.*)$')
   if t then
      target, heading = t, h
   end
   return trim(target), heading, alias
end

-- Wikilinks and Markdown links in one line. Each item:
-- { s = byte start (1-based, at '!' or '['), e = byte end, target, heading,
--   alias, embed, kind = 'wiki' | 'md', inner_s, inner_e }
function M.line_links(line)
   local out = {}
   local clean = strip_code(line)
   local init = 1
   while true do
      local s, e, bang, inner = clean:find('(!?)%[%[([^%[%]]-)%]%]', init)
      if not s then
         break
      end
      local target, heading, alias = M.split_wikilink(inner)
      out[#out + 1] = {
         s = s,
         e = e,
         kind = 'wiki',
         embed = bang == '!',
         target = target,
         heading = heading,
         alias = alias,
         inner_s = s + #bang + 2,
         inner_e = e - 2,
      }
      init = e + 1
   end
   init = 1
   while true do
      local s, e, bang, text, dest = clean:find('(!?)%[([^%[%]]*)%]%(([^()]*)%)', init)
      if not s then
         break
      end
      dest = trim(dest):gsub('^<(.*)>$', '%1')
      -- Skip URLs (scheme:...) and anchors in the same note handled below.
      if dest ~= '' and not dest:match('^%a[%w+.-]*:') then
         local d = dest:gsub('%s+".*"$', '')
         local path, heading = d:match('^(.-)#(.*)$')
         path = path or d
         out[#out + 1] = {
            s = s,
            e = e,
            kind = 'md',
            embed = bang == '!',
            target = require('tektite.util').url_decode(path),
            heading = heading and require('tektite.util').url_decode(heading) or nil,
            alias = text,
         }
      end
      init = e + 1
   end
   table.sort(out, function(a, b) return a.s < b.s end)
   return out
end

-- Obsidian comments (%%...%%), inline or across lines. `open` says whether
-- a comment is open at the start of the line. Returns the spans { s, e }
-- (1-based, inclusive, delimiters included) and whether one is still open
-- at the end of the line.
function M.comment_spans(line, open)
   local clean = strip_code(line)
   local spans, start, pos = {}, open and 1 or nil, 1
   while true do
      local s = clean:find('%%', pos, true)
      if not s then
         break
      end
      if start then
         spans[#spans + 1] = { start, s + 1 }
         start = nil
      else
         start = s
      end
      pos = s + 2
   end
   if start and start <= #line then
      spans[#spans + 1] = { start, #line }
   end
   return spans, start ~= nil
end

-- `line` with the spans blanked out, keeping its length.
function M.blank(line, spans)
   for _, sp in ipairs(spans) do
      line = line:sub(1, sp[1] - 1) .. string.rep(' ', sp[2] - sp[1] + 1) .. line:sub(sp[2] + 1)
   end
   return line
end

-- Footnotes in one line: references [^label], inline footnotes ^[text] and
-- a definition [^label]: at the start of the line. Each item: { s, e,
-- label } (e at the closing ']'), with def = true for a definition or
-- inline = true (label is then the text).
function M.line_footnotes(line)
   local out = {}
   local clean = strip_code(line)
   local init = 1
   local ds, de, label = clean:find('^%[%^([^%]%s]+)%]:')
   if ds then
      out[1] = { s = ds, e = de - 1, label = label, def = true }
      init = de + 1
   end
   local pos = init
   while true do
      local s, e, l = clean:find('%[%^([^%]%s]+)%]', pos)
      if not s then
         break
      end
      out[#out + 1] = { s = s, e = e, label = l }
      pos = e + 1
   end
   pos = init
   while true do
      local s, e, body = clean:find('%^(%b[])', pos)
      if not s then
         break
      end
      out[#out + 1] = { s = s, e = e, label = body:sub(2, -2), inline = true }
      pos = e + 1
   end
   table.sort(out, function(a, b) return a.s < b.s end)
   return out
end

-- Tags in one line: { s, e, tag } with s at '#'.
function M.line_tags(line)
   local out = {}
   if line:match('^%s*#+%s') then
      -- A heading line can still hold tags after the heading marker.
      line = line:gsub('^(%s*)(#+)', function(sp, h) return sp .. string.rep(' ', #h) end)
   end
   local clean = strip_code(line)
   -- Blank out links so "[[Note#Heading]]" and URLs with fragments are not tags.
   clean = clean:gsub('%[%[.-%]%]', function(m) return string.rep(' ', #m) end)
   clean = clean:gsub('%b()', function(m) return string.rep(' ', #m) end)
   clean = clean:gsub('%a[%w+.-]*://%S+', function(m) return string.rep(' ', #m) end)
   local init = 1
   while true do
      local s, e, tag = clean:find('#([%w_/%-\128-\255]+)', init)
      if not s then
         break
      end
      local prev = s > 1 and clean:sub(s - 1, s - 1) or ' '
      if prev:match('[%s(,;]') and tag:match('[^%d]') then
         tag = tag:gsub('/+$', '')
         out[#out + 1] = { s = s, e = s + #tag, tag = tag }
      end
      init = e + 1
   end
   return out
end

-- Iterate the lines of a note with their context: calls fn(lnum, line,
-- ctx) where ctx.kind is 'frontmatter', 'code' or 'text'.
function M.walk(lines, fn)
   local fm_end = 0
   if lines[1] and lines[1]:match('^%-%-%-%s*$') then
      for i = 2, #lines do
         if lines[i]:match('^%-%-%-%s*$') or lines[i]:match('^%.%.%.%s*$') then
            fm_end = i
            break
         end
      end
   end
   local fence = nil
   for i, line in ipairs(lines) do
      local kind
      if i <= fm_end then
         kind = 'frontmatter'
      elseif fence then
         kind = 'code'
         local f = line:match('^%s*([`~][`~][`~]+)%s*$')
         if f and f:sub(1, 1) == fence:sub(1, 1) and #f >= #fence then
            fence = nil
         end
      else
         local f = line:match('^%s*([`~][`~][`~]+)')
         if f and (f:sub(1, 1) == '~' or not line:sub(#f + 1):find('`', 1, true)) then
            fence = f
            kind = 'code'
         else
            kind = 'text'
         end
      end
      fn(i, line, kind)
   end
   return fm_end
end

function M.heading(line)
   local hashes, text = line:match('^(#+)%s+(.-)%s*$')
   if hashes and #hashes <= 6 then
      text = text:gsub('%s+#+$', '')
      return #hashes, text
   end
   local only = line:match('^(#+)%s*$')
   if only and #only <= 6 then
      return #only, ''
   end
end

function M.parse(lines)
   local res = { links = {}, tags = {}, headings = {}, aliases = {}, words = 0 }
   local fm = {}
   res.frontmatter_end = M.walk(lines, function(lnum, line, kind)
      if kind == 'frontmatter' then
         if lnum > 1 then
            fm[#fm + 1] = line
         end
         return
      end
      if kind == 'code' then
         for _ in line:gmatch('%S+') do
            res.words = res.words + 1
         end
         return
      end
      local level, text = M.heading(line)
      if level then
         res.headings[#res.headings + 1] = { level = level, text = text, lnum = lnum }
      end
      for _, l in ipairs(M.line_links(line)) do
         l.lnum = lnum
         res.links[#res.links + 1] = l
      end
      for _, t in ipairs(M.line_tags(line)) do
         t.lnum = lnum
         res.tags[#res.tags + 1] = t
      end
      for _ in line:gmatch('%S+') do
         res.words = res.words + 1
      end
   end)
   if #fm > 0 then
      res.aliases = yaml_list(fm, { aliases = true, alias = true })
      for _, tag in ipairs(yaml_list(fm, { tags = true, tag = true })) do
         for t in tag:gmatch('[^%s,]+') do
            t = t:gsub('^#', '')
            if t ~= '' then
               res.tags[#res.tags + 1] = { tag = t, lnum = 1, frontmatter = true }
            end
         end
      end
   end
   return res
end

function M.split_lines(text)
   local lines = vim.split(text, '\n', { plain = true })
   for i, l in ipairs(lines) do
      if l:sub(-1) == '\r' then
         lines[i] = l:sub(1, -2)
      end
   end
   return lines
end

return M
