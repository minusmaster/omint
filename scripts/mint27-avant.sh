#!/usr/bin/env bash
# À lancer sur Mint 22.3, session CINNAMON, juste avant « sudo mintupgrade ».
# Sans sudo : contrôles et simulation seulement. Avec sudo : instantané Timeshift, puis retrait
# (sans purge) de Hyprland : mintupgrade doit rétrograder libinput et libxkbcommon, ce que le
# Hyprland du PPA interdit. La couche /opt/omarchy et les configurations ne sont pas touchées.
set -euo pipefail
export LC_ALL=C
die() { echo "ARRÊT : $*" >&2; exit 1; }

command grep -q '^RELEASE=22.3' /etc/linuxmint/info || die "ce script est prévu pour Mint 22.3"
[[ -f $(dirname "$0")/../build/debs/uwsm-step/uwsm_0.26.4-1ppa1_all.deb ]] || die "uwsm 0.26.4 (.deb) absent de build/debs/uwsm-step"

mapfile -t pkgs < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' |
  awk '$1=="ii" && $2 ~ /^(hypr|libhypr|libaquamarine|libudis86|libxcb-errors1|libsdbus-c\+\+(2|-dev)$|waybar$|pix-dbg$|xdg-desktop-portal-hyprland$)/{print $2}')
((${#pkgs[@]})) || { echo "Hyprland déjà retiré : rien à faire."; exit 0; }
sim=$(apt-get -s remove "${pkgs[@]}")
extra=$(awk '/^Remv/{print $2}' <<<"$sim" | command grep -vxFf <(printf '%s\n' "${pkgs[@]}") || true)
[[ -z $extra ]] || die "le retrait emporterait aussi : $extra"
echo "Simulation OK : ${#pkgs[@]} paquets à retirer, aucun autre."
((EUID == 0)) || { echo "Sans sudo : rien n'a été modifié."; exit 0; }

pgrep -x Hyprland >/dev/null && die "Hyprland tourne : ouvrir une session Cinnamon d'abord"
if compgen -G '/sys/class/power_supply/BAT*' >/dev/null; then
  [[ $(cat /sys/class/power_supply/AC/online) == 1 ]] || die "brancher le secteur"
fi
# Relu par mint27-apres.sh : seules les applis présentes ici seront réinstallées.
avant=$(cd "$(dirname "$0")/.." && pwd)/state/avant-mint27
mkdir -p "$avant"
dpkg -l | awk '/^ii/{print $2,$3}' >"$avant/dpkg.txt"
timeshift --create --comments "avant Mint 27" --scripted
# Bibliothèques de quickshell : protégées de l'autoremove final de mintupgrade.
ldd /opt/omarchy/quickshell/0.3.1/bin/quickshell | awk '$3 ~ /^\// && $3 !~ /^\/opt/{print $3}' |
  while read -r l; do f=$(readlink -f "$l"); dpkg -S "$f" 2>/dev/null || dpkg -S "${f#/usr}" 2>/dev/null || true; done |
  cut -d: -f1 | sort -u | xargs -r apt-mark manual >/dev/null
apt-mark manual foot udiskie uwsm util-linux-extra >/dev/null
apt-get remove -y "${pkgs[@]}"
echo "PRÊT. Lancer maintenant : sudo mintupgrade"
