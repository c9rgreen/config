-- One more column between a row's left edge and its icon. On the hovered
-- row it takes the row's fill, so the icon doesn't touch the notch that
-- theme.toml draws there. Every row gets it, so the icons stay aligned.
Entity:children_add(function() return " " end, 1500)
