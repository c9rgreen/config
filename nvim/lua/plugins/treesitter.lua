-- Treesitter

-- Rebuild outdated parsers whenever vim.pack updates the plugin: its queries
-- change with it, and fail against parsers built for the old revision.
-- Must be registered before vim.pack.add().
vim.api.nvim_create_autocmd('PackChanged', {
   callback = function(ev)
      if ev.data.spec.name == 'nvim-treesitter' and ev.data.kind == 'update' then
         if not ev.data.active then
            vim.cmd.packadd('nvim-treesitter')
         end
         vim.cmd('TSUpdate')
      end
   end,
})

vim.pack.add({
   'https://github.com/nvim-treesitter/nvim-treesitter',
   'https://github.com/nvim-treesitter/nvim-treesitter-context',
})

-- Install treesitter parsers on demand, driven by the buffer's filetype
local ts = require('nvim-treesitter')
local available = ts.get_available()

-- Quarto is markdown with executable chunks; the markdown parser handles its
-- ```{lang} fences
vim.treesitter.language.register('markdown', 'quarto')

local function start(buf, lang)
   vim.treesitter.start(buf, lang)
   vim.bo[buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
   -- Window-local fold options go to the windows showing the buffer, not the
   -- current window — the async install callback may fire after a switch.
   for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      vim.wo[win][0].foldmethod = 'expr'
      if lang == 'markdown' then
         vim.wo[win][0].foldexpr = "v:lua.require'frontmatter'.foldexpr()"
         require('frontmatter').close(win)
      else
         vim.wo[win][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
      end
   end
end

vim.api.nvim_create_autocmd('FileType', {
   group = vim.api.nvim_create_augroup('config_treesitter', { clear = true }),
   callback = function(args)
      local lang = vim.treesitter.language.get_lang(args.match) or args.match
      if not vim.list_contains(available, lang) then
         return
      end
      if vim.list_contains(ts.get_installed(), lang) then
         start(args.buf, lang)
      else
         ts.install({ lang }):await(vim.schedule_wrap(function(err)
            -- The buffer may be gone by now, and the install may have failed
            -- without reporting an error.
            if not err
               and vim.api.nvim_buf_is_valid(args.buf)
               and vim.list_contains(ts.get_installed(), lang)
            then
               start(args.buf, lang)
            end
         end))
      end
   end,
})

-- Display the context of the cursor in a sticky header
require('treesitter-context').setup()
