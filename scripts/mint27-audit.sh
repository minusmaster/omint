#!/usr/bin/env bash
# État d'une machine avant la migration vers Mint 27. Lecture seule, sans sudo.
# À distance : ssh UTILISATEUR@ADRESSE bash -s < scripts/mint27-audit.sh
export LC_ALL=C
t() { printf '\n=== %s\n' "$1"; }
o=$HOME/omarchy-mint
t "Système"; hostname; command grep -E '^(RELEASE|CODENAME)' /etc/linuxmint/info; uname -r; uptime
lscpu | command grep 'Model name'; free -h | sed -n 2p
[[ -d /sys/firmware/efi ]] && echo "démarrage EFI" || echo "démarrage BIOS"; mokutil --sb-state 2>/dev/null
t "Disques (prévoir 25 Go libres sur /, plus l'instantané Timeshift)"
df -hT -x tmpfs -x devtmpfs -x squashfs -x efivarfs -x fuse.sshfs; lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT | command grep -v loop
t "Carte graphique et modules compilés"; lspci -k | command grep -A3 -Ei 'vga|3d controller'; dkms status 2>/dev/null
t "Paquets"; echo "en attente : $(apt list --upgradable 2>/dev/null | command grep -c upgradable)"; dpkg --audit; apt-mark showhold
dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Version}\n' | command grep -E '^ii  ?(hyprland|hyprland-guiutils|hyprlock|hypridle|waybar|uwsm|foot|udiskie|mintupgrade|timeshift|qgis|pix|libreoffice-writer|virtualbox|docker-ce|gawk|mawk) '
t "Dépôts tiers"; command grep -hE '^(deb |URIs)' /etc/apt/sources.list.d/* 2>/dev/null
t "Timeshift"; ls -la /etc/timeshift/timeshift.json 2>&1; command grep -E 'backup_device_uuid|btrfs_mode|do_first_run' /etc/timeshift/timeshift.json 2>/dev/null
t "Couche Omarchy"; ls /opt/omarchy; dpkg-divert --list | command grep omarchy; ls /usr/share/wayland-sessions
ldd /opt/omarchy/quickshell/0.3.1/bin/quickshell | command grep 'not found' || echo "quickshell : bibliothèques présentes"
sha256sum /opt/omarchy/bin/omarchy-battery-status /opt/omarchy/bin/omarchy-update-available 2>&1
t "Dépôt omarchy-mint"; git -C "$o" log --oneline -3; git -C "$o" status --short | head; ls "$o/build/debs/uwsm-step"
t "Configuration de la session"; ls -la ~/.config/hypr-omarchy ~/.config/omarchy ~/.config/omarchy/plugins ~/.config/omarchy/bar/modules 2>&1; cat ~/.config/hyprland-xdg-terminals.list
t "Matériel mesuré par la barre"; cat /sys/class/hwmon/hwmon*/name | paste -sd' '; ls /sys/class/power_supply
t "Sessions ouvertes"; loginctl --no-legend; pgrep -ax Hyprland || echo "Hyprland ne tourne pas"
exit 0
