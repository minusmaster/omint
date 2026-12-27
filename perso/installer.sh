#!/bin/bash
# Réglages personnels par-dessus une session Omarchy déjà installée : module de mesures,
# disposition de la barre, veille automatique (seulement si la machine a une batterie).
# Simulation par défaut ; --appliquer pour copier. Un fichier différent est sauvegardé avant.
# À lancer en utilisateur. Ensuite, dans la session Omarchy : scripts/applets-fr.py.
set -euo pipefail
((EUID != 0)) || { echo "À lancer sans sudo." >&2; exit 1; }
src=$(cd "$(dirname "$0")/home" && pwd)
apply=0; [[ ${1:-} == --appliquer ]] && apply=1
batteries=${PERSO_BATTERIES:-/sys/class/power_supply/BAT*}
autostart=$HOME/.config/hypr-omarchy/autostart.lua
stamp=$(date +%Y%m%d-%H%M%S)
[[ -f $autostart ]] || { echo "ARRÊT : session Omarchy absente ($autostart)" >&2; exit 1; }
if compgen -G "$batteries" >/dev/null; then veille=1; else veille=0; echo "Pas de batterie : veille automatique ignorée"; fi

while IFS= read -r -d '' f; do
  rel=${f#"$src"/}
  [[ $rel == *veille* && $veille == 0 ]] && continue
  if cmp -s "$f" "$HOME/$rel"; then echo "identique  $rel"; continue; fi
  # Barre déjà passée aux applets traduites : la remplacer casserait la bascule.
  if [[ $rel == */shell.json ]] && grep -qs "\"$USER\.clock\"" "$HOME/$rel"; then
    echo "conservé   $rel (applets déjà traduites)"; continue
  fi
  if [[ -e $HOME/$rel ]]; then echo "remplacé   $rel (sauvegarde .bak-$stamp)"; else echo "ajouté     $rel"; fi
  ((apply)) || continue
  mkdir -p "$(dirname "$HOME/$rel")"
  [[ ! -e $HOME/$rel ]] || cp -p "$HOME/$rel" "$HOME/$rel.bak-$stamp"
  cp -p "$f" "$HOME/$rel"
done < <(find "$src" -type f -print0 | sort -z)

if ((veille)) && ! grep -q 'veille-batterie.conf' "$autostart"; then
  echo "complété   .config/hypr-omarchy/autostart.lua (sauvegarde .bak-$stamp)"
  if ((apply)); then
    cp -p "$autostart" "$autostart.bak-$stamp"
    cat >>"$autostart" <<'LUA'

-- Veille après 30 min d'inactivité, écran verrouillé et sur batterie seulement.
o.launch_on_start("hypridle -q -c " .. os.getenv("HOME") .. "/.config/hypr-omarchy/veille-batterie.conf")
LUA
  fi
fi

command -v superlight >/dev/null || echo "À installer : superlight"
((! veille)) || command -v hypridle >/dev/null || echo "À installer : hypridle"
((apply)) || { echo "Simulation : rien n'a été modifié (--appliquer pour copier)."; exit 0; }
((veille)) && echo "Reste à faire si la veille est masquée : sudo ~/.config/hypr-omarchy/activer-veille.sh"
echo "Reste à faire dans la session Omarchy : scripts/applets-fr.py, puis omarchy-restart-shell"
