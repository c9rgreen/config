-- One more column between a row's left edge and its icon. On the hovered
-- row it takes the row's fill, so the icon doesn't touch the notch that
-- theme.toml draws there. Every row gets it, so the icons stay aligned.
Entity:children_add(function() return " " end, 1500)

-- Draw the hovered row's left end in the terminal's background on the row's
-- fill, the reverse of Yazi's own colors for it. That lets a plain powerline
-- arrow cut the notch. See [indicator] in theme.toml.
function Entity:padding()
	local style = self._file.is_hovered and self:style_rev()
	if not style then
		return " "
	end
	return ui.Span(th.indicator.padding.open):style(style:reverse())
end
