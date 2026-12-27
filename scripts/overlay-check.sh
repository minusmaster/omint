#!/bin/bash
# Contrôles statiques de la couche Mint (overlay/, config/, patches/).
# Lecture seule : n'installe rien, ne lance ni session ni shell. Les essais qui
# exécutent quelque chose (Hyprland --verify-config, node) travaillent dans un
# dossier temporaire supprimé à la fin.
#
# Usage : scripts/overlay-check.sh
# Code de sortie 0 si tous les contrôles passent.

set -uo pipefail
source "$(dirname "$0")/../lib/common.sh"

UP="$OMM_ROOT/build/omarchy-${OMARCHY_TAG}"
OV="$OMM_ROOT/overlay"
CF="$OMM_ROOT/config"
PT="$OMM_ROOT/patches"
fail=0
check() { if eval "$2"; then ok "$1"; else warn "ÉCHEC : $1"; fail=1; fi; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

[[ -d $UP/.git && $(git -C "$UP" rev-parse HEAD) == "$OMARCHY_COMMIT" ]] ||
  die "Omarchy ${OMARCHY_TAG} de référence absent ou différent : $UP"

echo "== 1. Patches : upstream + patch = version Mint"
for p in "$PT"/*.patch; do
  name=$(basename "$p" .patch)
  cp "$UP/bin/$name" "$tmp/$name"
  if patch --quiet -o "$tmp/$name.patched" "$tmp/$name" <"$p" >/dev/null 2>&1 &&
    cmp -s "$tmp/$name.patched" "$OV/bin/$name"; then
    ok "$name.patch reproduit overlay/bin/$name"
  else
    warn "ÉCHEC : $name.patch ne reproduit pas overlay/bin/$name"
    fail=1
  fi
done

echo "== 2. Chaque fichier de overlay/bin est documenté"
for f in "$OV"/bin/*; do
  name=$(basename "$f")
  if [[ -f $PT/$name.patch ]] || grep -q "omarchy-mint" "$f" 2>/dev/null; then
    :
  else
    warn "ÉCHEC : overlay/bin/$name n'est ni patché ni commenté « omarchy-mint »"
    fail=1
  fi
  grep -qF "\`$name\`" "$PT/PORTING-MATRIX.md" || grep -qF "$name" "$PT/PORTING-MATRIX.md" ||
    { warn "ÉCHEC : $name absent de patches/PORTING-MATRIX.md"; fail=1; }
done
ok "overlay/bin : $(find "$OV/bin" -mindepth 1 | wc -l) entrée(s) vérifiée(s)"

echo "== 3. Syntaxe"
for f in "$OV"/bin/* "$OV"/libexec/*; do
  [[ -L $f ]] && continue
  head -1 "$f" | grep -q '^#!/bin/bash' && { bash -n "$f" || { warn "ÉCHEC : syntaxe $f"; fail=1; }; }
done
sh -n "$OV/libexec/omarchy-mint-env" || { warn "ÉCHEC : syntaxe omarchy-mint-env (sh)"; fail=1; }
command -v dash >/dev/null && { dash -n "$OV/libexec/omarchy-mint-env" || { warn "ÉCHEC : syntaxe omarchy-mint-env (dash)"; fail=1; }; }
if command -v shellcheck >/dev/null; then
  shellcheck -S warning "$OV"/bin/* "$OV"/libexec/* || fail=1
else
  warn "shellcheck absent : contrôle non effectué (aucune installation)"
fi
ok "syntaxe bash/sh vérifiée"

echo "== 4. Motifs interdits dans les fichiers écrits pour Mint (hors commentaires)"
mint_files=()
for f in "$OV"/bin/* "$OV"/libexec/*; do
  [[ -L $f || -f $PT/$(basename "$f").patch ]] && continue
  mint_files+=("$f")
done
scan() { # $1 = motif ; $2 = libellé
  local hits
  hits=$(grep -HnE "$1" "${mint_files[@]}" 2>/dev/null | grep -vE '^[^:]+:[0-9]+:\s*#' || true)
  if [[ -z $hits ]]; then ok "aucun : $2"; else warn "ÉCHEC : $2"; echo "$hits" | sed 's/^/     /'; fail=1; fi
}
scan '/usr/share/omarchy' '/usr/share/omarchy'
scan '\b(pacman|yay|paru|makepkg)\b' 'pacman / yay / paru'
scan '(^|[;&|(]\s*|\bthen\s+|\bdo\s+)sudo\b|\bpkexec\b' 'sudo / pkexec'
scan '\bgsettings (set|reset)\b|\bdconf (write|load|reset)\b' 'gsettings / dconf en écriture'
scan '\bxdg-settings\b|\bxdg-mime default\b|\bxdg-user-dirs-update\b|\bgit config --global\b' 'xdg-settings / xdg-mime / xdg-user-dirs / git config --global'
scan '\.config/(kitty|Code|Cursor|VSCodium|obsidian|fontconfig)\b|\.claude\b|\.codex\b|\.XCompose|keyrings' 'écritures vers des configurations partagées'
# systemctl : seul le lanceur de session l'utilise, et uniquement de façon
# temporaire (--user, masque --runtime, fichiers dans $XDG_RUNTIME_DIR).
session_launcher="$OV/libexec/omarchy-mint-session"
mint_files_saved=("${mint_files[@]}")
mint_files=()
polkit_guard="$OV/libexec/omarchy-mint-polkit-guard"
for f in "${mint_files_saved[@]}"; do [[ $f == "$session_launcher" || $f == "$polkit_guard" ]] || mint_files+=("$f"); done
scan '\bsystemctl\b' 'systemctl (hors lanceur de session et garde polkit)'
# Garde polkit : systemctl uniquement en lecture (« systemctl --user show »).
hits=$(grep -nE '\bsystemctl\b' "$polkit_guard" | grep -vE '^[0-9]+:\s*#' | grep -vE 'systemctl --user show ' || true)
if [[ -z $hits ]]; then ok "garde polkit : systemctl en lecture seule"; else warn "ÉCHEC : garde polkit, systemctl hors lecture"; echo "$hits" | sed 's/^/     /'; fail=1; fi
mint_files=("$session_launcher")
scan '\-\-global\b|\-\-system\b|\b(enable|disable|isolate|daemon-reexec|preset|reenable|link|edit)\b' 'lanceur : aucune action systemd persistante ou globale'
hits=$(grep -nE '\b(un)?mask\b' "$session_launcher" | grep -vE '^[0-9]+:\s*#' | grep -v -- '--runtime' || true)
if [[ -z $hits ]]; then ok "lanceur : masques uniquement --runtime"; else warn "ÉCHEC : masque non temporaire"; echo "$hits" | sed 's/^/     /'; fail=1; fi
hits=$(grep -nE '\.config/systemd|/etc/' "$session_launcher" | grep -vE '^[0-9]+:\s*#' || true)
if [[ -z $hits ]]; then ok "lanceur : aucune écriture dans ~/.config/systemd ni /etc"; else warn "ÉCHEC : chemin persistant dans le lanceur"; echo "$hits" | sed 's/^/     /'; fail=1; fi
if grep -qE '^\s*exec\s+uwsm' "$session_launcher"; then warn "ÉCHEC : uwsm lancé par exec (restauration impossible)"; fail=1; else ok "lanceur : uwsm sans exec"; fi
mint_files=("${mint_files_saved[@]}")
hypr_hits=0
for f in "$OV"/bin/*; do
  [[ -f $PT/$(basename "$f").patch ]] || continue
  if grep -vE '^\s*#' "$f" | grep -qE '\.config/hypr/'; then
    warn "ÉCHEC : $(basename "$f") vise encore ~/.config/hypr/"
    hypr_hits=1
    fail=1
  fi
done
((hypr_hits)) || ok "versions patchées : plus aucune cible ~/.config/hypr/"

echo "== 5. Cohérence des versions"
check "lanceur quickshell = quickshell ${QUICKSHELL_TAG#v}" \
  'grep -q "^QUICKSHELL_VERSION=\"${QUICKSHELL_TAG#v}\"" "$OV/bin/quickshell"'
check "lanceur quickshell = Qt $QT_VERSION" 'grep -q "^QT_VERSION=\"$QT_VERSION\"" "$OV/bin/quickshell"'
check "omarchy-mint-env = Omarchy $OMARCHY_TAG" \
  'grep -q "^OMARCHY_MINT_UPSTREAM_VERSION=$OMARCHY_TAG" "$OV/libexec/omarchy-mint-env"'
check "hyprland.lua = Omarchy $OMARCHY_TAG" \
  'grep -q "/opt/omarchy/upstream/$OMARCHY_TAG" "$CF/hypr-omarchy/hyprland.lua"'
check "qs est un lien vers quickshell" '[[ $(readlink "$OV/bin/qs") == quickshell ]]'

echo "== 6. Configuration Hyprland (Hyprland --verify-config, HOME temporaire)"
if command -v Hyprland >/dev/null; then
  mkdir -p "$tmp/home/.config"
  cp -r "$CF/hypr-omarchy" "$tmp/home/.config/"
  out=$(env -i HOME="$tmp/home" PATH=/usr/bin:/bin OMARCHY_PATH="$UP" XDG_RUNTIME_DIR="$tmp" \
    timeout 60 Hyprland --verify-config -c "$tmp/home/.config/hypr-omarchy/hyprland.lua" 2>&1)
  check "config/hypr-omarchy : « config ok »" 'grep -q "^config ok" <<<"$out"'
  ls "$tmp/home/.config" | grep -qx hypr && { warn "ÉCHEC : ~/.config/hypr créé"; fail=1; }
else
  warn "Hyprland absent : contrôle non effectué"
fi

echo "== 7. Extension de menu (analyseur et fusion d'Omarchy, node)"
if command -v node >/dev/null; then
  res=$(node - "$UP" "$CF/omarchy/extensions/omarchy-menu.jsonc" <<'JS'
const fs=require("fs"),vm=require("vm"),[up,ext]=process.argv.slice(2),c={};vm.createContext(c);
vm.runInContext(fs.readFileSync(up+"/shell/plugins/menu/MenuModel.js","utf8"),c);
const d=c.parseMenuJsonc(fs.readFileSync(up+"/default/omarchy/omarchy-menu.jsonc","utf8"));
const u=c.parseMenuJsonc(fs.readFileSync(ext,"utf8"));const m=c.mergeMenuSources(d,u);
let bad=0;for(const e of d){const g=m.items[e.id];for(const k of Object.keys(e)){if(k==="order"||k==="action"||k==="when")continue;if(JSON.stringify(g[k])!==JSON.stringify(e[k]))bad++}}
const unknown=u.filter(e=>!d.find(x=>x.id===e.id)).length;
const hypr=Object.keys(m.items).filter(i=>/\.config\/hypr\//.test(JSON.stringify(m.items[i]))&&m.items[i].when!=="false").length;
console.log(u.length+" "+bad+" "+unknown+" "+hypr);
JS
)
  read -r n bad unknown hypr <<<"$res"
  check "extension lisible ($n entrées)" '[[ ${n:-0} -gt 0 ]]'
  check "aucun champ modifié hors action/when" '[[ $bad == 0 ]]'
  check "aucun identifiant inconnu" '[[ $unknown == 0 ]]'
  check "aucune entrée visible vers ~/.config/hypr/" '[[ $hypr == 0 ]]'
else
  warn "node absent : contrôle non effectué"
fi

echo
if ((fail == 0)); then ok "Tous les contrôles statiques passent."; else warn "Au moins un contrôle a échoué."; fi
exit "$fail"
