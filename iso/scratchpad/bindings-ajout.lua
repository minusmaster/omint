
-- Scratchpad (Super + S) : bordure orange pour la fenêtre active, pour le distinguer de l'espace de travail
hl.window_rule({ match = { workspace = "special:scratchpad" }, border_color = "rgb(ff9e3b)" })

-- Scratchpad : Super + Maj + S envoie la fenêtre active dedans, Super + Alt + S la sort vers l'espace courant
hl.unbind("SUPER + SHIFT + S")
o.bind("SUPER + SHIFT + S", "Send window to scratchpad", hl.dsp.window.move({ workspace = "special:scratchpad", follow = false }))
hl.unbind("SUPER + ALT + S")
o.bind("SUPER + ALT + S", "Move window out of scratchpad", "omint-scratchpad-sortir")
