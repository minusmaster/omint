-- omarchy-mint — point d'entrée Hyprland de la session Omarchy.
--
-- Installé dans ~/.config/hypr-omarchy/hyprland.lua et chargé EXPLICITEMENT par
-- `Hyprland -c ~/.config/hypr-omarchy/hyprland.lua` (lanceur omarchy-mint-session).
-- ~/.config/hypr (session Hyprland classique) n'est jamais lu ni modifié.
--
-- Même structure que config/hypr/hyprland.lua d'Omarchy v4.0.4, avec trois
-- adaptations Mint :
--   1. Omarchy vit dans /opt/omarchy/upstream/<version> (OMARCHY_PATH), jamais
--      dans /usr/share/omarchy ;
--   2. les chemins d'Omarchy (default.hypr.paths) sont fixés ici, pour ne pas
--      dépendre de la présence de OMARCHY_PATH dans l'environnement ;
--   3. les modules « hypr.* » (monitors, input, bindings…) sont cherchés dans
--      ~/.config/hypr-omarchy et JAMAIS dans ~/.config/hypr.

local home = os.getenv("HOME")

local function env_or(name, fallback)
  local value = os.getenv(name)
  if value == nil or value == "" then
    return fallback
  end
  return value
end

local omarchy_path = env_or("OMARCHY_PATH", "/opt/omarchy/upstream/v4.0.4")
local config_home = env_or("XDG_CONFIG_HOME", home .. "/.config")
local hypr_omarchy_dir = config_home .. "/hypr-omarchy"

-- Chemin des modules et rechargement (bootstrap d'Omarchy, non modifié).
dofile(omarchy_path .. "/default/hypr/bootstrap.lua")

-- 1. Omarchy upstream en tête du chemin des modules (bootstrap retombe sur
--    /usr/share/omarchy si OMARCHY_PATH est absent de l'environnement).
package.path = omarchy_path .. "/?.lua;" .. package.path

-- 2. Chemins d'Omarchy, même table que default/hypr/paths.lua. Doit suivre le
--    bootstrap, qui vide les modules « default.hypr.* » à chaque rechargement.
package.loaded["default.hypr.paths"] = {
  home = home,
  config_home = config_home,
  state_home = env_or("XDG_STATE_HOME", home .. "/.local/state"),
  omarchy_path = omarchy_path,
}

-- 3. « hypr.X » → ~/.config/hypr-omarchy/X.lua, placé avant les chercheurs
--    standard. Un module absent provoque une erreur explicite plutôt qu'un
--    repli silencieux sur ~/.config/hypr/X.lua.
local function hypr_omarchy_searcher(name)
  if name:sub(1, 5) ~= "hypr." then
    return nil
  end
  local file = hypr_omarchy_dir .. "/" .. name:sub(6):gsub("%.", "/") .. ".lua"
  local loader, err = loadfile(file)
  if loader then
    return loader, file
  end
  return function()
    error("omarchy-mint : module " .. name .. " introuvable (" .. tostring(err) .. ")")
  end, file
end
table.insert(package.searchers, 2, hypr_omarchy_searcher)

-- Valeurs par défaut d'Omarchy (non modifiées).
require("default.hypr.omarchy")

-- Spécificités Linux Mint (PATH de la couche Mint, variables de session).
require("hypr.mint")

-- Personnalisations de la session Omarchy, chargées après les valeurs par défaut.
require("hypr.monitors")
require("hypr.input")
require("hypr.bindings")
require("hypr.looknfeel")
require("hypr.autostart")

-- Bascules dynamiques d'Omarchy (état dans ~/.local/state/omarchy/toggles/hypr).
require("default.hypr.toggles")
