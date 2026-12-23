-- tumbleweed.task.detail — one task as markdown, its attributes and its
-- annotations, for the picker's preview.

local cli = require('tumbleweed.task.cli')

local M = {}

local function date(s)
   local t = cli.epoch(s)
   if not t then
      return nil
   end
   local fmt = os.date('%H:%M', t) == '00:00' and '%a %Y-%m-%d' or '%a %Y-%m-%d %H:%M'
   return ('%s (%s)'):format(os.date(fmt, t), cli.relative(s))
end

local DATES = {
   { 'due', 'Due' }, { 'scheduled', 'Scheduled' }, { 'wait', 'Wait' }, { 'until', 'Until' },
   { 'start', 'Started' }, { 'entry', 'Entered' }, { 'modified', 'Modified' }, { 'end', 'Ended' },
}

function M.lines(t)
   local lines = { '# ' .. t.description:gsub('[\r\n]+', ' '), '' }
   local function field(label, value)
      if value ~= nil and value ~= '' then
         lines[#lines + 1] = ('- **%s** %s'):format(label, tostring(value))
      end
   end

   field('ID', t.id ~= 0 and t.id or nil)
   field('Status', t.status)
   field('Project', t.project)
   field('Priority', t.priority)
   field('Tags', t.tags and table.concat(vim.tbl_map(function(tag) return '+' .. tag end, t.tags), ' '))
   for _, d in ipairs(DATES) do
      field(d[2], date(t[d[1]]))
   end
   field('Recur', t.recur)
   field('Depends', t.depends and (#t.depends .. ' tasks'))
   field('Urgency', t.urgency and ('%.2f'):format(t.urgency))
   field('UUID', '`' .. t.uuid .. '`')

   if t.annotations and #t.annotations > 0 then
      vim.list_extend(lines, { '', '## Annotations', '' })
      for _, a in ipairs(t.annotations) do
         local when = cli.epoch(a.entry)
         local text = a.description:gsub('[\r\n]+', ' ')
         lines[#lines + 1] = ('- *%s* %s'):format(when and os.date('%Y-%m-%d', when) or '', text)
      end
   end

   return lines
end

return M
