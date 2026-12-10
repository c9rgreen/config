-- tektite.mathtext — typeset simple TeX as Unicode text for reading mode:
-- Greek letters, operators, arrows, relations, \frac, \sqrt, sub- and
-- superscripts, \mathbb and friends. Unknown commands are kept as typed.

local M = {}

local symbols = {
   alpha = 'α', beta = 'β', gamma = 'γ', delta = 'δ', epsilon = 'ε', varepsilon = 'ε', zeta = 'ζ',
   eta = 'η', theta = 'θ', vartheta = 'ϑ', iota = 'ι', kappa = 'κ', lambda = 'λ', mu = 'μ', nu = 'ν',
   xi = 'ξ', pi = 'π', varpi = 'ϖ', rho = 'ρ', varrho = 'ϱ', sigma = 'σ', varsigma = 'ς', tau = 'τ',
   upsilon = 'υ', phi = 'ϕ', varphi = 'φ', chi = 'χ', psi = 'ψ', omega = 'ω',
   Gamma = 'Γ', Delta = 'Δ', Theta = 'Θ', Lambda = 'Λ', Xi = 'Ξ', Pi = 'Π', Sigma = 'Σ',
   Upsilon = 'Υ', Phi = 'Φ', Psi = 'Ψ', Omega = 'Ω',
   sum = '∑', prod = '∏', coprod = '∐', int = '∫', iint = '∬', iiint = '∭', oint = '∮',
   infty = '∞', partial = '∂', nabla = '∇', forall = '∀', exists = '∃', nexists = '∄',
   emptyset = '∅', varnothing = '∅', ['in'] = '∈', notin = '∉', ni = '∋', subset = '⊂',
   supset = '⊃', subseteq = '⊆', supseteq = '⊇', cup = '∪', cap = '∩', bigcup = '⋃',
   bigcap = '⋂', setminus = '∖', wedge = '∧', land = '∧', vee = '∨', lor = '∨', neg = '¬',
   lnot = '¬', oplus = '⊕', otimes = '⊗', odot = '⊙', times = '×', div = '÷', cdot = '·',
   ast = '∗', star = '⋆', circ = '∘', bullet = '•', pm = '±', mp = '∓',
   leq = '≤', le = '≤', geq = '≥', ge = '≥', neq = '≠', ne = '≠', approx = '≈', equiv = '≡',
   sim = '∼', simeq = '≃', cong = '≅', propto = '∝', ll = '≪', gg = '≫', prec = '≺', succ = '≻',
   perp = '⊥', parallel = '∥', mid = '∣', models = '⊨', vdash = '⊢',
   to = '→', rightarrow = '→', leftarrow = '←', gets = '←', leftrightarrow = '↔',
   Rightarrow = '⇒', Leftarrow = '⇐', Leftrightarrow = '⇔', implies = '⟹', iff = '⟺',
   mapsto = '↦', uparrow = '↑', downarrow = '↓', longrightarrow = '⟶', longleftarrow = '⟵',
   ldots = '…', cdots = '⋯', vdots = '⋮', ddots = '⋱', dots = '…',
   angle = '∠', triangle = '△', square = '□', prime = '′', degree = '°', hbar = 'ℏ', ell = 'ℓ',
   Re = 'ℜ', Im = 'ℑ', aleph = 'ℵ', sqrt = '√', surd = '√', langle = '⟨', rangle = '⟩',
   lceil = '⌈', rceil = '⌉', lfloor = '⌊', rfloor = '⌋', lvert = '|', rvert = '|', vert = '|',
   Vert = '‖', quad = '  ', qquad = '    ', [','] = ' ', [';'] = ' ', [':'] = ' ', ['!'] = '',
   ['{'] = '{', ['}'] = '}', ['%'] = '%', ['$'] = '$', ['#'] = '#', ['&'] = '&', ['_'] = '_',
   ['\\'] = ' ', lim = 'lim', sin = 'sin', cos = 'cos', tan = 'tan', log = 'log', ln = 'ln',
   exp = 'exp', max = 'max', min = 'min', sup = 'sup', inf = 'inf', det = 'det', deg = 'deg',
   gcd = 'gcd', mod = 'mod', bmod = 'mod', arg = 'arg', dim = 'dim', ker = 'ker',
}

local sup = {
   ['0'] = '⁰', ['1'] = '¹', ['2'] = '²', ['3'] = '³', ['4'] = '⁴', ['5'] = '⁵', ['6'] = '⁶',
   ['7'] = '⁷', ['8'] = '⁸', ['9'] = '⁹', ['+'] = '⁺', ['-'] = '⁻', ['='] = '⁼', ['('] = '⁽',
   [')'] = '⁾', a = 'ᵃ', b = 'ᵇ', c = 'ᶜ', d = 'ᵈ', e = 'ᵉ', f = 'ᶠ', g = 'ᵍ', h = 'ʰ', i = 'ⁱ',
   j = 'ʲ', k = 'ᵏ', l = 'ˡ', m = 'ᵐ', n = 'ⁿ', o = 'ᵒ', p = 'ᵖ', r = 'ʳ', s = 'ˢ', t = 'ᵗ',
   u = 'ᵘ', v = 'ᵛ', w = 'ʷ', x = 'ˣ', y = 'ʸ', z = 'ᶻ', T = 'ᵀ', ['′'] = '′', [' '] = ' ',
}
local sub = {
   ['0'] = '₀', ['1'] = '₁', ['2'] = '₂', ['3'] = '₃', ['4'] = '₄', ['5'] = '₅', ['6'] = '₆',
   ['7'] = '₇', ['8'] = '₈', ['9'] = '₉', ['+'] = '₊', ['-'] = '₋', ['='] = '₌', ['('] = '₍',
   [')'] = '₎', a = 'ₐ', e = 'ₑ', h = 'ₕ', i = 'ᵢ', j = 'ⱼ', k = 'ₖ', l = 'ₗ', m = 'ₘ', n = 'ₙ',
   o = 'ₒ', p = 'ₚ', r = 'ᵣ', s = 'ₛ', t = 'ₜ', u = 'ᵤ', v = 'ᵥ', x = 'ₓ', [' '] = ' ',
}

local blackboard = { R = 'ℝ', N = 'ℕ', Z = 'ℤ', Q = 'ℚ', C = 'ℂ', P = 'ℙ', H = 'ℍ', E = '𝔼', ['1'] = '𝟙' }
local calligraphic = { A = '𝒜', B = 'ℬ', C = '𝒞', D = '𝒟', E = 'ℰ', F = 'ℱ', G = '𝒢', H = 'ℋ', L = 'ℒ', M = 'ℳ', N = '𝒩', O = '𝒪', P = '𝒫', R = 'ℛ', S = '𝒮', T = '𝒯' }

local function chars(s)
   local out = {}
   for ch in s:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
      out[#out + 1] = ch
   end
   return out
end

local function script(text, map, marker)
   local out = {}
   for _, ch in ipairs(chars(text)) do
      if not map[ch] then
         if #chars(text) == 1 then
            return marker .. text
         end
         return marker .. '(' .. text .. ')'
      end
      out[#out + 1] = map[ch]
   end
   return table.concat(out)
end

-- Read a {group} or single token starting at position i of s.
local function group(s, i)
   while s:sub(i, i) == ' ' do
      i = i + 1
   end
   local c = s:sub(i, i)
   if c == '{' then
      local depth, j = 0, i
      while j <= #s do
         local cj = s:sub(j, j)
         if cj == '\\' then
            j = j + 1
         elseif cj == '{' then
            depth = depth + 1
         elseif cj == '}' then
            depth = depth - 1
            if depth == 0 then
               return s:sub(i + 1, j - 1), j + 1
            end
         end
         j = j + 1
      end
      return s:sub(i + 1), #s + 1
   elseif c == '\\' then
      local name = s:match('^\\(%a+)', i)
      if name then
         return '\\' .. name, i + 1 + #name
      end
      return s:sub(i, i + 1), i + 2
   end
   local ch = s:match('^[%z\1-\127\194-\244][\128-\191]*', i) or ''
   return ch, i + #ch
end

local function needs_parens(s)
   return chars(s)[2] ~= nil and not s:match('^%b()$')
end

-- `s` in superscript characters, or nil when one has no superscript form.
function M.superscript(s)
   local out = {}
   for _, ch in ipairs(chars(s)) do
      if not sup[ch] or ch == ' ' then
         return nil
      end
      out[#out + 1] = sup[ch]
   end
   return table.concat(out)
end

function M.convert(s)
   local out = {}
   local i = 1
   while i <= #s do
      local c = s:sub(i, i)
      if c == '\\' then
         local name = s:match('^\\(%a+)', i)
         if not name then
            local sym = s:sub(i + 1, i + 1)
            out[#out + 1] = symbols[sym] or sym
            i = i + 2
         else
            i = i + 1 + #name
            if name == 'frac' or name == 'dfrac' or name == 'tfrac' then
               local a, b
               a, i = group(s, i)
               b, i = group(s, i)
               a, b = M.convert(a), M.convert(b)
               if needs_parens(a) then
                  a = '(' .. a .. ')'
               end
               if needs_parens(b) then
                  b = '(' .. b .. ')'
               end
               out[#out + 1] = a .. '/' .. b
            elseif name == 'sqrt' then
               local a
               a, i = group(s, i)
               a = M.convert(a)
               out[#out + 1] = '√' .. (needs_parens(a) and ('(' .. a .. ')') or a)
            elseif name == 'mathbb' or name == 'mathcal' or name == 'mathrm' or name == 'text'
               or name == 'mathbf' or name == 'mathit' or name == 'textbf' or name == 'operatorname'
               or name == 'mathsf' or name == 'boldsymbol' then
               local a
               a, i = group(s, i)
               local map = name == 'mathbb' and blackboard or name == 'mathcal' and calligraphic or nil
               local conv = {}
               for _, ch in ipairs(chars(name:match('^text') and a or M.convert(a))) do
                  conv[#conv + 1] = map and map[ch] or ch
               end
               out[#out + 1] = table.concat(conv)
            elseif name == 'left' or name == 'right' or name == 'big' or name == 'Big' or name == 'bigg' or name == 'displaystyle' then
               -- Sizing commands: drop them, keep the delimiter.
            elseif name == 'begin' or name == 'end' then
               local _
               _, i = group(s, i)
            elseif name == 'overline' or name == 'bar' then
               local a
               a, i = group(s, i)
               local conv = {}
               for _, ch in ipairs(chars(M.convert(a))) do
                  conv[#conv + 1] = ch .. '̅'
               end
               out[#out + 1] = table.concat(conv)
            elseif name == 'hat' or name == 'vec' or name == 'dot' or name == 'tilde' then
               local a
               a, i = group(s, i)
               local mark = ({ hat = '̂', vec = '⃗', dot = '̇', tilde = '̃' })[name]
               out[#out + 1] = M.convert(a) .. mark
            elseif name == 'tag' then
               local a
               a, i = group(s, i)
               out[#out + 1] = '    (' .. a .. ')'
            elseif symbols[name] then
               out[#out + 1] = symbols[name]
            else
               out[#out + 1] = '\\' .. name
            end
         end
      elseif c == '^' or c == '_' then
         local a
         a, i = group(s, i + 1)
         a = M.convert(a)
         out[#out + 1] = script(a, c == '^' and sup or sub, c)
      elseif c == '{' or c == '}' then
         i = i + 1
      elseif c == '&' then
         out[#out + 1] = ' '
         i = i + 1
      else
         local ch = s:match('^[%z\1-\127\194-\244][\128-\191]*', i) or c
         out[#out + 1] = ch
         i = i + #ch
      end
   end
   return table.concat(out)
end

return M
