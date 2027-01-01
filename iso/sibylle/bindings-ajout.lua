-- Sibylle, gestionnaire de mots de passe (Super + Alt + P) : fenêtre flottante, absente des captures d'écran
o.bind("SUPER + ALT + P", "Passwords (Sibylle)", "sibylle --launcher")
o.window("^fr\\.omint\\.sibylle$", { float = true, center = true, size = { 440, 560 }, no_screen_share = true })
