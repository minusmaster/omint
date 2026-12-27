#!/bin/bash
# Étape 0 — sauvegarde de ~/.config/hypr et capture de l'état initial.
#
# - Copie ~/.config/hypr vers ~/.config/hypr.backup-AAAAMMJJ-HHMMSS/ (cp -a)
#   et vérifie que la copie est identique (manifeste sha256).
# - Capture dans state/baseline-<date>/ tout ce qui permettra de prouver plus
#   tard qu'aucun fichier de la session Hyprland actuelle, de Cinnamon ou du
#   système n'a été modifié en dehors de ce qui est journalisé.
#
# Idempotent : si state/baseline-initial existe déjà, rien n'est recréé
# (l'état initial doit rester celui d'avant toute modification).
# Lecture seule sur le système : aucun sudo nécessaire.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

if [[ -L $OMM_STATE/baseline-initial && ${1:-} != "--force" ]]; then
  skip "État initial $(readlink "$OMM_STATE/baseline-initial")"
  exit 0
fi

ts=$(timestamp)
base="$OMM_STATE/baseline-$ts"
mkdir -p "$base"/{user,system}

# --- 1. Sauvegarde de ~/.config/hypr ---------------------------------------
src="$HOME/.config/hypr"
dst="$HOME/.config/hypr.backup-$ts"
if [[ ! -e $src ]]; then
  # Machine sans autre configuration Hyprland (Cinnamon seul) : rien à sauvegarder ;
  # l'absence est enregistrée, et baseline-verify vérifie qu'elle persiste.
  manifest "$src" > "$base/user/hypr.manifest"
  : > "$base/user/hypr-backup.path"
  ok "$src absent : aucune sauvegarde nécessaire (absence enregistrée)"
else
[[ -d $src ]] || die "$src n'est pas un dossier"
[[ ! -e $dst ]] || die "$dst existe déjà"

info "Sauvegarde $src → $dst"
cp -a "$src" "$dst"
manifest "$src" > "$base/user/hypr.manifest"
manifest "$dst" > "$base/user/hypr-backup.manifest"
if ! diff -q "$base/user/hypr.manifest" "$base/user/hypr-backup.manifest" >/dev/null; then
  die "La copie $dst diffère de l'original : sauvegarde invalide"
fi
echo "$dst" > "$base/user/hypr-backup.path"
ok "Sauvegarde vérifiée ($(grep -c '^f ' "$base/user/hypr.manifest") fichiers identiques)"
fi

# --- 2. Configurations dont dépend la session Hyprland actuelle -------------
companions=(waybar rofi swaync kitty wlogout wallust btop fastfetch)
info "Manifestes + archive des configurations associées : ${companions[*]}"
for d in "${companions[@]}"; do
  manifest "$HOME/.config/$d" > "$base/user/config-$d.manifest"
done
present=()
for d in "${companions[@]}"; do [[ -e $HOME/.config/$d ]] && present+=("$d"); done
if (( ${#present[@]} )); then
  tar -C "$HOME/.config" -czf "$base/user/companions.tar.gz" "${present[@]}"
  ok "Archive $(du -h "$base/user/companions.tar.gz" | cut -f1)"
else
  ok "Aucune de ces configurations n'existe : pas d'archive"
fi

# --- 3. Préférences partagées avec Cinnamon ---------------------------------
info "Export dconf (préférences Cinnamon/GNOME)"
dconf dump / > "$base/user/dconf-full.ini"
{
  for s in org.cinnamon.desktop.interface org.gnome.desktop.interface; do
    gsettings list-recursively "$s"
  done
} > "$base/user/gsettings-interface.txt"
ok "dconf : $(wc -l < "$base/user/dconf-full.ini") lignes"

# --- 4. Autres fichiers utilisateur sensibles --------------------------------
{
  for f in .bashrc .profile .bash_profile .XCompose .config/mimeapps.list \
           .config/xdg-terminals.list .config/hyprland-xdg-terminals.list; do
    if [[ -e $HOME/$f ]]; then
      printf '%s  %s\n' "$(sha256sum < "$HOME/$f" | cut -d' ' -f1)" "$f"
    else
      printf 'absent  %s\n' "$f"
    fi
  done
} > "$base/user/dotfiles.sha256"
for d in .config/environment.d .config/uwsm .config/omarchy .config/hypr-omarchy \
         .local/state/omarchy .local/share/fonts .config/autostart; do
  manifest "$HOME/$d" > "$base/user/$(echo "$d" | tr '/' '_').manifest"
done
ls -1A "$HOME/.config" > "$base/user/config-toplevel.list"
[[ ! -e $HOME/.config/hypr/hyprland.lua ]] || warn "~/.config/hypr/hyprland.lua existe déjà !"

# --- 5. État système (lecture seule) ----------------------------------------
info "État système"
for d in /usr/share/wayland-sessions /usr/share/xsessions /etc/pam.d /etc/lightdm /etc/ld.so.conf.d /etc/environment.d \
         /etc/apt/sources.list.d /etc/profile.d /usr/share/xdg-desktop-portal; do
  manifest "$d" > "$base/system/$(echo "${d#/}" | tr '/' '_').manifest" 2>/dev/null || true
done
for f in /etc/environment /etc/apt/sources.list; do
  [[ -e $f ]] && printf '%s  %s\n' "$(sha256sum < "$f" | cut -d' ' -f1)" "$f"
done > "$base/system/etc-files.sha256"
ls -la /opt > "$base/system/opt.list"
dpkg-query -W -f '${Package}\t${Version}\t${db:Status-Abbrev}\n' | LC_ALL=C sort > "$base/system/dpkg.tsv"
flatpak list --columns=application,version,installation > "$base/system/flatpak.list" 2>/dev/null || true
systemctl --user list-unit-files --state=enabled --no-legend > "$base/system/systemd-user-enabled.list" 2>/dev/null || true
LC_ALL=C apt-cache policy > "$base/system/apt-policy.txt" 2>/dev/null || true

# --- 6. Métadonnées -----------------------------------------------------------
{
  echo "date=$(date -Iseconds)"
  echo "host=$(hostname)"
  echo "os=$(. /etc/os-release; echo "$PRETTY_NAME")"
  echo "kernel=$(uname -r)"
  echo "hyprland=$(Hyprland --version 2>/dev/null | head -1)"
  echo "qt_system=$(dpkg-query -W -f '${Version}' libqt6core6t64 2>/dev/null)"
  echo "session=${XDG_CURRENT_DESKTOP:-}/${XDG_SESSION_TYPE:-}"
} > "$base/meta.env"

ln -sfn "baseline-$ts" "$OMM_STATE/baseline-initial"
ok "État initial : $base"
if [[ -s $base/user/hypr-backup.path ]]; then ok "Sauvegarde Hyprland : $dst"; else ok "Aucune configuration Hyprland à sauvegarder"; fi
