#!/bin/bash
# Compare l'état actuel à l'état initial (state/baseline-initial).
#
# Usage : scripts/baseline-verify.sh [--diff]
#   --diff  affiche le détail des différences
#
# Code de sortie : 0 si la session Hyprland actuelle (~/.config/hypr) est
# strictement identique à l'état initial, 1 sinon. Les autres écarts sont
# signalés pour examen (ils peuvent venir d'un usage normal de la machine :
# mise à jour apt, préférence modifiée à la main…) et comparés au journal
# state/system-changes.tsv des modifications attendues.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"

show_diff=0
[[ ${1:-} == "--diff" ]] && show_diff=1

base="$OMM_STATE/baseline-initial"
[[ -d $base ]] || die "Aucun état initial : lancer d'abord scripts/baseline-create.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

hypr_status=0

compare() {
  local label="$1" ref="$2" cur="$3"
  if diff -q "$ref" "$cur" >/dev/null 2>&1; then
    ok "IDENTIQUE  $label"
    return 0
  fi
  warn "MODIFIÉ    $label"
  (( show_diff )) && diff -u "$ref" "$cur" | sed 's/^/           /' | head -60
  return 1
}

echo "État initial : $(readlink -f "$base")"
echo

echo "== Session Hyprland actuelle"
manifest "$HOME/.config/hypr" > "$tmp/hypr.manifest"
compare "~/.config/hypr" "$base/user/hypr.manifest" "$tmp/hypr.manifest" || hypr_status=1
if [[ -e $HOME/.config/hypr/hyprland.lua ]]; then
  warn "INTERDIT   ~/.config/hypr/hyprland.lua existe"
  hypr_status=1
fi
backup=$(cat "$base/user/hypr-backup.path")
if [[ -n $backup ]]; then
  manifest "$backup" > "$tmp/hypr-backup.manifest"
  compare "sauvegarde $backup" "$base/user/hypr-backup.manifest" "$tmp/hypr-backup.manifest" || true
else
  echo "  (aucune sauvegarde : ~/.config/hypr était absent à l'état initial)"
fi

for m in "$base"/user/config-*.manifest; do
  d=$(basename "$m" .manifest); d=${d#config-}
  manifest "$HOME/.config/$d" > "$tmp/c.manifest"
  compare "~/.config/$d" "$m" "$tmp/c.manifest" || true
done

echo
echo "== Préférences Cinnamon / GNOME (dconf)"
dconf dump / > "$tmp/dconf.ini"
compare "dconf (toutes préférences)" "$base/user/dconf-full.ini" "$tmp/dconf.ini" || true
{
  for s in org.cinnamon.desktop.interface org.gnome.desktop.interface; do
    gsettings list-recursively "$s"
  done
} > "$tmp/gs.txt"
compare "gsettings *.desktop.interface (thème)" "$base/user/gsettings-interface.txt" "$tmp/gs.txt" || true

echo
echo "== Fichiers personnels"
while read -r sum f; do
  if [[ -e $HOME/$f ]]; then cur=$(sha256sum < "$HOME/$f" | cut -d' ' -f1); else cur=absent; fi
  if [[ $cur == "$sum" ]]; then ok "IDENTIQUE  ~/$f"; else warn "MODIFIÉ    ~/$f ($sum → $cur)"; fi
done < "$base/user/dotfiles.sha256"

echo
echo "== Système"
for m in "$base"/system/*.manifest; do
  name=$(basename "$m" .manifest)
  d="/$(echo "$name" | tr '_' '/')"
  manifest "$d" > "$tmp/s.manifest" 2>/dev/null || true
  compare "$d" "$m" "$tmp/s.manifest" || true
done
dpkg-query -W -f '${Package}\t${Version}\t${db:Status-Abbrev}\n' | LC_ALL=C sort > "$tmp/dpkg.tsv"
if ! compare "paquets dpkg" "$base/system/dpkg.tsv" "$tmp/dpkg.tsv"; then
  # diff renvoie 1 quand il y a des différences : ne pas interrompre le rapport.
  { diff "$base/system/dpkg.tsv" "$tmp/dpkg.tsv" || true; } | grep -E '^[<>]' | sed 's/^/           /' | head -40 || true
  # Chaque paquet ajouté ou retiré doit figurer dans le journal omarchy-mint.
  { diff "$base/system/dpkg.tsv" "$tmp/dpkg.tsv" || true; } | awk '/^[<>]/{print $2}' | sort -u | while read -r pkg; do
    if grep -qP "^apt\t$pkg\t" "$OMM_STATE/system-changes.tsv" 2>/dev/null; then
      ok "           $pkg : journalisé (attendu)"
    elif grep -qP "^apt-upgrade\t$pkg\t" "$OMM_STATE/system-changes.tsv" 2>/dev/null; then
      ok "           $pkg : mise à niveau journalisée (attendue)"
    else
      warn "           $pkg : NON journalisé par omarchy-mint"
    fi
  done
fi

if [[ -s $OMM_STATE/system-changes.tsv ]]; then
  echo
  echo "== Modifications système journalisées par omarchy-mint"
  sed 's/^/   /' "$OMM_STATE/system-changes.tsv"
fi

echo
if (( hypr_status == 0 )); then
  ok "Session Hyprland actuelle intacte."
else
  warn "La session Hyprland actuelle a changé depuis l'état initial."
fi
exit "$hypr_status"
