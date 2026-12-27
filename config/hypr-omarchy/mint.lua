-- omarchy-mint — spécificités Linux Mint de la session Omarchy.
--
-- Chargé par ~/.config/hypr-omarchy/hyprland.lua juste après les valeurs par
-- défaut d'Omarchy. Mêmes valeurs que overlay/libexec/omarchy-mint-env, pour les
-- processus lancés par Hyprland (autostart, raccourcis, shell).

local paths = require("default.hypr.paths")

local overlay_bin = "/opt/omarchy/bin"
local upstream_bin = paths.omarchy_path .. "/bin"

-- default/hypr/envs.lua place $OMARCHY_PATH/bin en tête du PATH ; la couche Mint
-- doit passer devant pour que ses adaptations remplacent les scripts d'origine.
local entries = { overlay_bin, upstream_bin }
local seen = { [overlay_bin] = true, [upstream_bin] = true }
for entry in (os.getenv("PATH") or "/usr/local/bin:/usr/bin:/bin"):gmatch("[^:]+") do
  if not seen[entry] then
    table.insert(entries, entry)
    seen[entry] = true
  end
end
hl.env("PATH", table.concat(entries, ":"))

hl.env("OMARCHY_PATH", paths.omarchy_path)
hl.env("OMARCHY_MINT_SESSION", "1")

-- Polices propres à la session (voir overlay/bin/omarchy-font-set).
local fontconfig_file = paths.config_home .. "/omarchy/fontconfig/fonts.conf"
local handle = io.open(fontconfig_file, "r")
if handle then
  handle:close()
  hl.env("FONTCONFIG_FILE", fontconfig_file)
end

-- Hyprland 0.57 : quirks:skip_non_kms_dmabuf_formats (activé par défaut) retire
-- des formats annoncés aux clients ceux que KMS ne sait pas afficher. Le plan
-- primaire de l'Intel HD 5500 (Broadwell) n'accepte pas ARGB8888 : Mesa ne
-- propose alors plus aucune config EGL avec alpha sous Wayland et les calques
-- transparents de quickshell (fond des panneaux de la barre) s'affichent en noir.
hl.config({
  quirks = {
    skip_non_kms_dmabuf_formats = false,
  },
})
