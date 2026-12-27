#!/bin/bash
# perso/installer.sh dans un HOME temporaire : simulation, copie, sauvegarde, relance, sans batterie.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
run() { HOME=$T/$1 PERSO_BATTERIES=$2 "$repo/perso/installer.sh" "${@:3}" >"$T/log"; }
tree() { (cd "$T/$1" && find . -type f -exec sha256sum {} + | sort); }
for h in portable fixe; do
  mkdir -p "$T/$h/.config/omarchy"; cp -r "$repo/config/hypr-omarchy" "$T/$h/.config/"; echo '{}' >"$T/$h/.config/omarchy/shell.json"
done
touch "$T/BAT0"
avant=$(tree portable); run portable "$T/BAT*"; [[ $(tree portable) == "$avant" ]]
run portable "$T/BAT*" --appliquer
[[ $(cat "$T"/portable/.config/omarchy/shell.json.bak-*) == '{}' ]]
cmp "$repo/perso/home/.config/omarchy/shell.json" "$T/portable/.config/omarchy/shell.json"
[[ -x $T/portable/.config/hypr-omarchy/veille-batterie.sh ]]
apres=$(tree portable); run portable "$T/BAT*" --appliquer; [[ $(tree portable) == "$apres" ]]
[[ $(grep -c '^o.launch_on_start.*veille-batterie' "$T/portable/.config/hypr-omarchy/autostart.lua") == 1 ]]
sed -i "s/omarchy.clock/$USER.clock/" "$T/portable/.config/omarchy/shell.json"
apres=$(tree portable); run portable "$T/BAT*" --appliquer; [[ $(tree portable) == "$apres" ]]
run fixe "$T/aucune*" --appliquer; [[ -z $(find "$T/fixe" -name '*veille*') ]]
[[ $(grep -c veille "$T/fixe/.config/hypr-omarchy/autostart.lua") == 0 ]]
echo "perso : OK"
