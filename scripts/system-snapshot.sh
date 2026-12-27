#!/bin/bash
# omarchy-mint — instantané de l'état système utile aux étapes root (lecture seule).
#
# Usage : scripts/system-snapshot.sh <nom>        (ex. pre-uwsm, post-uwsm)
# Écrit state/snapshots/<nom>-<horodatage>/ et le lien state/snapshots/<nom>.
# Comparaison : diff -r state/snapshots/pre-uwsm state/snapshots/post-uwsm
#
# Aucune écriture hors de state/ ; aucun sudo (les fichiers illisibles en
# utilisateur sont ignorés et comptés).

set -uo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

name=${1:?Usage : $0 <nom>}
dir="$OMM_STATE/snapshots/$name-$(timestamp)"
mkdir -p "$dir"
cd "$dir" || exit 1

units=(fumon.service foot-server.service foot-server.socket hypridle.service swaync.service waybar.service)
hashes() { # liste « chemin<TAB>sha256 » ou « chemin<TAB>ABSENT »
  local f
  for f in "$@"; do
    if [[ -f $f ]]; then printf '%s\t%s\n' "$f" "$(sha256sum <"$f" | cut -d' ' -f1)"
    elif [[ -e $f || -L $f ]]; then printf '%s\t%s\n' "$f" "PRÉSENT (non fichier)"
    else printf '%s\tABSENT\n' "$f"; fi
  done
}

# Paquets
dpkg-query -W >dpkg-query-W.txt
dpkg-query -W -f='${binary:Package}\t${Version}\t${db:Status-Abbrev}\n' | sort >dpkg-status.tsv
dpkg --get-selections >dpkg-selections.txt

# systemd (utilisateur, global, état des paquets)
LC_ALL=C systemctl --user list-unit-files --no-pager --no-legend | sort >systemctl-user-unit-files.txt
for u in "${units[@]}"; do
  printf '%s\tuser:%s\tglobal:%s\n' "$u" \
    "$(LC_ALL=C systemctl --user show -p LoadState,ActiveState,SubState,UnitFileState,UnitFilePreset --value "$u" | paste -sd,)" \
    "$(LC_ALL=C systemctl --global is-enabled "$u" 2>&1 | head -1)"
done >units-state.tsv
find /etc/systemd/user -printf '%P\t%y\t%l\n' 2>/dev/null | sort >etc-systemd-user.tsv
if [[ -d /etc/systemd/user-preset ]]; then
  find /etc/systemd/user-preset -printf '%P\t%y\t%m\t%u:%g\n' | sort >user-preset.tsv
  for f in /etc/systemd/user-preset/*; do [[ -f $f ]] && { echo "== $f"; cat "$f"; }; done >>user-preset.tsv
else
  echo "ABSENT /etc/systemd/user-preset" >user-preset.tsv
fi
ls /usr/lib/systemd/user-preset >usr-user-preset.txt
find /var/lib/systemd/deb-systemd-user-helper-enabled -printf '%P\t%y\t%s\n' 2>/dev/null | sort >dsh-user-state.tsv
LC_ALL=C systemctl --user show-environment | grep -E '^OMARCHY' >user-env-omarchy.txt || true
LC_ALL=C systemctl --user list-units --all --no-legend --plain 'fumon*' 'foot*' 'omm-*' >user-units-watch.txt 2>&1 || true
ps -eo pid=,comm= | awk '$2 ~ /^(fumon|foot|footclient)$/' >processes-watch.txt

# Alternatives et terminal
LC_ALL=C update-alternatives --query x-terminal-emulator >alternatives-x-terminal-emulator.txt
gsettings get org.cinnamon.desktop.default-applications.terminal exec >cinnamon-terminal.txt 2>&1

# LightDM et sessions : fichiers et visibilité (TryExec résolu)
{
  hashes /etc/lightdm/* /etc/lightdm/lightdm.conf.d/* /usr/share/lightdm/lightdm.conf.d/*
} >lightdm-files.tsv 2>/dev/null
for f in /usr/share/wayland-sessions/*.desktop /usr/share/xsessions/*.desktop; do
  tryexec=$(sed -n 's/^TryExec=//p' "$f" | head -1)
  if [[ -z $tryexec ]] || command -v "$tryexec" >/dev/null 2>&1; then vis=visible; else vis="cachée (TryExec=$tryexec absent)"; fi
  printf '%s\t%s\t%s\t%s\n' "$f" "$(sed -n 's/^Name=//p' "$f" | head -1)" "$vis" "$(sha256sum <"$f" | cut -d' ' -f1)"
done >sessions.tsv

# Fichiers /etc concernés
hashes /etc/xdg/foot/foot.ini /etc/systemd/user-preset/10-omarchy-mint.preset \
  /etc/environment /etc/xdg/autostart/*.desktop /etc/environment.d/* >etc-files.tsv
# Arborescence /etc lisible : chemin, type, taille, droits, cible des liens (sans dates)
find /etc -xdev -printf '%P\t%y\t%s\t%m\t%l\n' 2>/dev/null | sort >etc-tree.tsv
echo "$(find /etc -xdev 2>&1 >/dev/null | grep -c 'Permission')" >etc-unreadable-count.txt

# Menu des applications, Cinnamon, configuration utilisateur
ls /usr/share/applications >usr-share-applications.txt
dconf dump /org/cinnamon/ >dconf-org-cinnamon.ini 2>&1
find "$HOME/.config/cinnamon" "$HOME/.cinnamon" -type f -exec sha256sum {} + 2>/dev/null | sort -k2 >cinnamon-user-files.sha256
find "$HOME/.config/hypr" -type f -exec sha256sum {} + 2>/dev/null | sort -k2 >config-hypr.sha256
find "$HOME/.config/hypr" -printf '%P\t%y\t%l\n' | sort >config-hypr-tree.tsv
[[ -e $HOME/.config/hypr/hyprland.lua ]] && echo PRÉSENT >hyprland-lua.txt || echo ABSENT >hyprland-lua.txt
find "$HOME/.config/systemd" -printf '%P\t%y\t%l\n' 2>/dev/null | sort >config-systemd.tsv
ls -A "$HOME/.config" | grep -xE 'hypr-omarchy|omarchy' >config-omarchy-dirs.txt || true
find /opt/omarchy -maxdepth 2 -printf '%P\t%y\n' 2>/dev/null | sort >opt-omarchy.tsv
command -v xdg-terminal-exec >xdg-terminal-exec.txt 2>&1 || echo ABSENT >xdg-terminal-exec.txt

ln -sfn "$(basename "$dir")" "$OMM_STATE/snapshots/$name"
ok "Instantané : $dir ($(ls | wc -l) fichiers)"
