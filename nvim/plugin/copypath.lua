-- copypath: copy the current buffer's file path to the system clipboard
if vim.g.loaded_copypath then
   return
end
vim.g.loaded_copypath = true

-- Argument -> fnamemodify() modifier applied to the buffer's full path.
local forms = {
   absolute = ':p',
   relative = ':.',
   home = ':~',
   name = ':t',
   dir = ':h',
}

vim.api.nvim_create_user_command('CopyPath', function(cmd)
   local form = cmd.args ~= '' and cmd.args or 'absolute'
   local mod = forms[form]
   if not mod then
      return vim.notify('CopyPath: unknown form ' .. form, vim.log.levels.ERROR)
   end
   local file = vim.api.nvim_buf_get_name(0)
   if file == '' then
      return vim.notify('CopyPath: buffer has no file', vim.log.levels.ERROR)
   end
   local path = vim.fn.fnamemodify(file, mod)
   vim.fn.setreg('+', path)
   vim.notify('Copied ' .. path)
end, {
   nargs = '?',
   complete = function(lead)
      return vim.tbl_filter(function(f)
         return vim.startswith(f, lead)
      end, vim.tbl_keys(forms))
   end,
   desc = 'Copy the current file path to the system clipboard',
})
