#!/usr/bin/env bash
# À lancer sur Mint 27, session CINNAMON, après le redémarrage qui suit mintupgrade.
# Sans sudo : contrôles et simulation seulement. Avec sudo : réinstalle Hyprland (PPA, série
# resolute), uwsm 0.26.4 et les applis retirées par la montée de version, puis vérifie la couche.
set -euo pipefail
export LC_ALL=C
die() { echo "ARRÊT : $*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
qs=/opt/omarchy/quickshell/0.3.1/bin/quickshell

command grep -q '^UBUNTU_CODENAME=resolute' /etc/os-release || die "le système n'est pas sur la base resolute (Mint 27)"
command grep -q 'cppiber/hyprland/ubuntu resolute' <<<"$(apt-cache policy)" ||
  die "PPA cppiber/hyprland absent ou inactif pour resolute (voir /etc/apt/sources.list.d, puis apt update)"
[[ -z $(dpkg --audit) ]] || die "paquets à moitié configurés : dpkg --audit"

# --no-install-recommends : sinon un second démon de notifications entre en conflit avec quickshell.
# uwsm 0.26.4 : version validée par le lanceur, absente du PPA resolute (Ubuntu : 0.25.2).
pkgs=(hyprland hyprland-guiutils foot udiskie util-linux-extra ncurses-term
  "$root/build/debs/uwsm-step/uwsm_0.26.4-1ppa1_all.deb")
# Retirés par la montée de version : réinstallés seulement s'ils étaient là avant.
avant=$root/state/avant-mint27/dpkg.txt
[[ -s $avant ]] || die "liste des paquets d'avant la migration absente : $avant"
mapfile -t retires < <(awk '{print $1}' "$avant" | command grep -xE \
  'hyprlock|hypridle|hyprpicker|hyprsunset|xdg-desktop-portal-hyprland|waybar|pix|libreoffice-(calc|draw|gnome|impress|math|writer)|qgis|qgis-plugin-grass' || true)
echo "Applis d'avant à réinstaller : ${retires[*]:-aucune}"
pkgs+=("${retires[@]}")
sim=$(apt-get -s install --no-install-recommends "${pkgs[@]}") || die "simulation apt en échec"
! command grep '^Remv' <<<"$sim" || die "apt supprimerait des paquets (ci-dessus)"
command grep -E '^Inst hyprland ' <<<"$sim" || true
echo "Simulation OK."
((EUID == 0)) || { echo "Sans sudo : rien n'a été modifié."; exit 0; }

apt-get install -y --no-install-recommends "${pkgs[@]}"

echo "=== Contrôles"
fail=0
check() { if "${@:2}" >/dev/null 2>&1; then echo "OK    $1"; else echo "ÉCHEC $1"; fail=1; fi; }
check "Hyprland compilé pour resolute" bash -c "dpkg-query -W -f='\${Version}' hyprland | command grep -q resolute"
check "uwsm 0.26.4 s'exécute" uwsm --version
check "Hyprland s'exécute" Hyprland --version
check "quickshell : aucune bibliothèque manquante" bash -c "! ldd $qs | command grep 'not found'"
check "entrées Hyprland du paquet masquées" bash -c "[ \$(dpkg-divert --list | command grep -c omarchy) -eq 2 ]"
check "session « Hyprland (Omarchy) » présente" test -f /usr/share/wayland-sessions/hyprland-omarchy.desktop
check "PAM du verrouillage présent" test -f /etc/pam.d/omarchy-lock-password
((fail == 0)) || die "ne pas ouvrir la session Omarchy avant correction"
echo "PRÊT. Se déconnecter et choisir « Hyprland (Omarchy) »."
