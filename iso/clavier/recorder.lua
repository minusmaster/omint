-- Enregistre chaque raccourci déclaré pour que omarchy-clavier puisse le déplacer
-- (hyprctl ne donne pas l'action réelle des raccourcis Lua).
local function mint_canon(keys)
  local parts = {}
  for p in keys:gmatch("[^+]+") do parts[#parts + 1] = (p:gsub("^%s+", ""):gsub("%s+$", "")):lower() end
  local key = table.remove(parts)
  table.sort(parts)
  return table.concat(parts, "+") .. "|" .. key
end
MINT_BINDS = {}
if not MINT_BIND_HOOK then
  MINT_BIND_HOOK = true
  local hl_bind = hl.bind
  hl.bind = function(keys, dispatcher, opts)
    MINT_BINDS[mint_canon(keys)] = { dispatcher, opts }
    return hl_bind(keys, dispatcher, opts)
  end
end
function mint_move(from, to)
  local e = MINT_BINDS[mint_canon(from)]
  hl.unbind(from)
  if e then
    hl.bind(to, e[1], e[2])
  else
    hl.exec_cmd('omarchy-notification-send "clavier : raccourci introuvable : ' .. from .. '"')
  end
end

