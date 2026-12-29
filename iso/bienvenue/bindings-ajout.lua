-- Bienvenue + aide-mémoire (Super + F2) ; mises à jour système et Flatpak (Super + Ctrl + U)
o.bind("SUPER + F2", "Welcome and shortcuts", "omint-bienvenue")
o.bind("SUPER + CTRL + U", "Updates", "omarchy-update")
o.window("^omint-bienvenue$", { float = true, center = true })
