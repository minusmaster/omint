#!/bin/bash
# Exécuté DANS le chroot de l'ISO (par build-iso.sh) : Hyprland + Omarchy, Cinnamon retiré.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
R=/tmp/iso-src                      # dépôt copié par build-iso.sh
source "$R/versions.env"

# 1. Preset uwsm AVANT les paquets : pas d'unités globales fumon / foot-server.
install -D -m 0644 "$R/system/systemd/user-preset/10-omarchy-mint.preset" /etc/systemd/user-preset/10-omarchy-mint.preset

# 2. PPA Hyprland, puis paquets (sans recommandations : elles ajouteraient un démon de notifications concurrent).
add-apt-repository -y "$HYPRLAND_PPA"
apt-get update
pkgs=(foot udiskie ncurses-term xdg-desktop-portal-gtk xdg-desktop-portal-wlr
  "${FRESH_APT_TOOLS[@]}" "${FRESH_APT_RUNTIME_LIBS[@]}")
if ! apt-get install -y --no-install-recommends $(cat "$R/iso/hypr-pins.txt" | grep -v '^foot=\|^udiskie=') "${pkgs[@]}"; then
  echo "AVERTISSEMENT : versions épinglées introuvables, installation sans épinglage" >&2
  apt-get install -y --no-install-recommends hyprland hypridle hyprlock uwsm "${pkgs[@]}"
fi

# uwsm 0.26.4 (absent du PPA resolute ; Ubuntu n'a que la 0.25.2) : .deb vérifié de la session validée.
echo "ed1c3828915e5423df420edd56d389a892daf3bfcd2f26e412cc8645b496570b  /tmp/uwsm.deb" | sha256sum -c -
apt-get install -y --no-install-recommends /tmp/uwsm.deb
[[ $(dpkg-query -W -f '${Version}' uwsm) == 0.26.4-1ppa1 ]]

# 3. Cinnamon retiré (blueman dépend de « notification-daemon » fourni par cinnamon).
apt-get purge -y blueman cinnamon cinnamon-common cinnamon-session cinnamon-settings-daemon \
  cinnamon-control-center muffin muffin-common mint-meta-cinnamon
for p in notification-daemon dunst mako-notifier sway-notification-center; do
  ! dpkg -s "$p" >/dev/null 2>&1 || { echo "ERREUR : $p installé" >&2; exit 1; }
done

# 3b. Odysseus (gestionnaire de fichiers GTK4, GPL-3.0, projet de ToFpon) : installé pour tous dans /usr/local,
# avec les paquets facultatifs dont il tire ses fonctions (archives, PDF, vidéo, recherche, photos, favoris), et par défaut.
apt-get install -y --no-install-recommends python3-gi gir1.2-gtk-4.0 gir1.2-adw-1 python3-cairo python3-gi-cairo \
  python3-mutagen python3-pygments python3-pil 7zip qpdf ghostscript ffmpeg ffmpegthumbnailer poppler-utils lbzip2 pigz ripgrep mkvtoolnix \
  gir1.2-gexiv2-0.10 gir1.2-poppler-0.18 gir1.2-tracker-3.0
PREFIX=/usr/local sh "$R/iso/odysseus/install.sh"
test -x /usr/local/bin/odysseus
install -D -m 0644 "$R/iso/odysseus/LICENSE" /usr/share/doc/odysseus/LICENSE
install -d /etc/skel/.config
printf '[Default Applications]\ninode/directory=io.github.odysseus.Odysseus.desktop\n' >/etc/skel/.config/mimeapps.list
install -D -m 0755 "$R/iso/scratchpad/omint-scratchpad-status" /usr/local/bin/omint-scratchpad-status
install -D -m 0755 "$R/iso/scratchpad/omint-scratchpad-couleur" /usr/local/bin/omint-scratchpad-couleur
install -D -m 0755 "$R/iso/scratchpad/omint-scratchpad-sortir" /usr/local/bin/omint-scratchpad-sortir
install -d /etc/skel/.config/odysseus
printf '{"preview_visible": true}\n' >/etc/skel/.config/odysseus/settings.json
for p in notification-daemon dunst mako-notifier sway-notification-center; do
  ! dpkg -s "$p" >/dev/null 2>&1 || { echo "ERREUR : $p installé" >&2; exit 1; }
done

# 4. Sessions LightDM : seule « Hyprland (Omarchy) » ; session par défaut du live et de l'installation.
install -m 0644 "$R/system/wayland-sessions/hyprland-omarchy.desktop" /usr/share/wayland-sessions/hyprland-omarchy.desktop
for f in hyprland hyprland-uwsm; do
  dpkg-divert --local --rename --divert "/usr/share/wayland-sessions/$f.desktop$LIGHTDM_DIVERT_SUFFIX" \
    --add "/usr/share/wayland-sessions/$f.desktop"
done
sed -i 's/^user-session=.*/user-session=hyprland-omarchy/' /etc/lightdm/lightdm.conf.d/70-linuxmint.conf
grep -q '^user-session=hyprland-omarchy' /etc/lightdm/lightdm.conf.d/70-linuxmint.conf

# 5. Verrouillage (PAM), police Nerd Font, profil portable / poste fixe.
install -m 0644 "$R/system/pam.d/omarchy-lock-password" /etc/pam.d/omarchy-lock-password
install -d /usr/share/fonts/truetype/JetBrainsMonoNerd
cp -a /tmp/font-jbm/. /usr/share/fonts/truetype/JetBrainsMonoNerd/
fc-cache -f
install -m 0755 "$R/iso/omarchy-profil" /opt/omarchy/libexec/omarchy-profil
install -m 0755 "$R/iso/omarchy-iso-firstlogin" /opt/omarchy/libexec/omarchy-iso-firstlogin
install -m 0644 "$R/iso/omarchy-profil.service" /etc/systemd/system/omarchy-profil.service
systemctl enable omarchy-profil.service

# 6. Modèle de configuration pour tout nouvel utilisateur (live « mint » et compte installé).
skel=/etc/skel/.config
install -d "$skel"
cp -a /opt/omarchy/config/hypr-omarchy /opt/omarchy/config/omarchy "$skel"/
cp -a /opt/omarchy/config/xdg-terminal-exec/hyprland-xdg-terminals.list "$skel/hyprland-xdg-terminals.list"
printf '\n-- Premier démarrage : réglages génériques et applets en français.\no.launch_on_start("/opt/omarchy/libexec/omarchy-iso-firstlogin")\n' >>"$skel/hypr-omarchy/autostart.lua"

# Clavier visuel des raccourcis : script, enregistreur de raccourcis (hyprland.lua), raccourci Super+F1.
install -m 0755 "$R/iso/clavier/omarchy-clavier" /usr/local/bin/omarchy-clavier
install -m 0755 "$R/iso/clavier/omarchy-ecrans" /usr/local/bin/omarchy-ecrans
install -D -m 0644 "$R/iso/clavier/omarchy-ecrans.desktop" /usr/local/share/applications/omarchy-ecrans.desktop
python3 - "$skel/hypr-omarchy/hyprland.lua" "$R/iso/clavier/recorder.lua" <<'PY'
import sys
p, r = sys.argv[1:]
s, rec = open(p).read(), open(r).read()
m = "-- Valeurs par défaut d'Omarchy (non modifiées).\n"
assert s.count(m) == 1, "repère hyprland.lua introuvable"
open(p, "w").write(s.replace(m, rec + m))
PY
cat "$R/iso/clavier/bindings-ajout.lua" >>"$skel/hypr-omarchy/bindings.lua"

# Bienvenue + aide-mémoire (Super+F2, Super+Ctrl+U), affiché une fois au premier démarrage.
install -m 0755 "$R/iso/bienvenue/omint-bienvenue" /usr/local/bin/omint-bienvenue
install -D -m 0644 "$R/iso/bienvenue/omint-bienvenue.desktop" /usr/local/share/applications/omint-bienvenue.desktop
cat "$R/iso/bienvenue/bindings-ajout.lua" >>"$skel/hypr-omarchy/bindings.lua"
cat "$R/iso/scratchpad/bindings-ajout.lua" >>"$skel/hypr-omarchy/bindings.lua"
printf 'o.launch_on_start("omint-bienvenue --premier")\n' >>"$skel/hypr-omarchy/autostart.lua"
printf 'o.launch_on_start("omint-scratchpad-couleur")\n' >>"$skel/hypr-omarchy/autostart.lua"

# Applications Flatpak visibles du lanceur, y compris celles installées après le démarrage.
install -m 0755 "$R/iso/flatpak/omint-flatpak-sync" /usr/local/bin/omint-flatpak-sync
install -m 0644 "$R/iso/flatpak/omint-flatpak-sync.path" "$R/iso/flatpak/omint-flatpak-sync.service" /etc/systemd/user/
install -d /etc/systemd/user/default.target.wants
ln -sf ../omint-flatpak-sync.path /etc/systemd/user/default.target.wants/omint-flatpak-sync.path
ln -sf ../omint-flatpak-sync.service /etc/systemd/user/default.target.wants/omint-flatpak-sync.service

# Lanceurs et indicateur de mises à jour (Flatpak compris) : versions de iso/overlay-bin (copies de overlay/bin), même si stage/opt-omarchy est plus ancien.
for f in omarchy-launch-nautilus omarchy-launch-nautilus-cwd omarchy-update-available; do
  install -m 0755 "$R/iso/overlay-bin/$f" "/opt/omarchy/bin/$f"
done

# 7. Marque Omint : noms du système, installateur (écran d'accueil, couleurs, diaporama), fond d'écran.
B=$R/iso/branding
sed -i 's/^NAME=.*/NAME="Omint"/; s/^PRETTY_NAME=.*/PRETTY_NAME="Omint 27"/' /etc/os-release
sed -i 's/^DESCRIPTION=.*/DESCRIPTION="Omint 27"/; s/^EDITION=.*/EDITION="Omarchy"/; s/^GRUB_TITLE=.*/GRUB_TITLE=Omint 27/' /etc/linuxmint/info
sed -i 's/^DISTRIB_ID=.*/DISTRIB_ID=Omint/; s/^DISTRIB_DESCRIPTION=.*/DISTRIB_DESCRIPTION="Omint 27"/' /etc/lsb-release
printf 'Omint 27 \\n \\l\n\n' >/etc/issue
install -D -m 0644 "$B/omint-logo.png" /usr/share/pixmaps/omint-logo.png
install -m 0644 "$B/omint-logo-256.png" /usr/share/pixmaps/omint-logo-256.png
LI=/usr/share/live-installer
svg() { # svg FICHIER.png LARGEUR HAUTEUR SORTIE : enveloppe SVG (le code de l'installateur charge logo.svg et welcome.svg)
  printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="%s" height="%s" viewBox="0 0 %s %s"><image width="%s" height="%s" xlink:href="data:image/png;base64,%s"/></svg>\n' \
    "$2" "$3" "$2" "$3" "$2" "$3" "$(base64 -w0 "$1")" >"$4"
}
svg "$B/omint-logo-light-1024.png" 1024 1024 "$LI/welcome.svg"
svg "$B/omint-logo-light-256.png" 256 256 "$LI/logo.svg"
install -m 0644 "$B/slide-welcome.png" "$LI/slideshow/screenshots/welcome.png"
sed -i 's/Linux Mint/Omint/g' "$LI/slideshow/welcome.html"
cat "$B/installer.css" >>"$LI/style.css"
# Lanceur de l'installateur sous Wayland : sudo perd l'affichage, et l'installateur interroge aussi X11 (setxkbmap).
cat >/usr/local/bin/omint-installer <<'LAUNCHER'
#!/bin/bash
xhost +si:localuser:root >/dev/null 2>&1 || true
exec sudo env GDK_BACKEND=wayland WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}" \
  XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" DISPLAY="${DISPLAY:-:0}" /usr/bin/live-installer "$@"
LAUNCHER
chmod 0755 /usr/local/bin/omint-installer
install -d /usr/local/share/applications
sed -e '/^Name\[/d' -e 's/^Name=.*/Name=Install Omint/' -e 's#^Exec=.*#Exec=/usr/local/bin/omint-installer#' \
  /usr/share/applications/debian-installer-launcher.desktop >/usr/local/share/applications/debian-installer-launcher.desktop
grep -q '^Exec=/usr/local/bin/omint-installer' /usr/local/share/applications/debian-installer-launcher.desktop
# Animation de démarrage Plymouth (système installé : l'installateur régénère l'initrd avec ce thème).
PT=/usr/share/plymouth/themes
install -d "$PT/omint-logo"
cp "$B/plymouth-omint-logo/." "$PT/omint-logo/" -r
for f in bullet entry lock capslock keyboard keymap-render; do cp "$PT/mint-logo/$f.png" "$PT/omint-logo/"; done
update-alternatives --install "$PT/default.plymouth" default.plymouth "$PT/omint-logo/omint-logo.plymouth" 200
update-alternatives --set default.plymouth "$PT/omint-logo/omint-logo.plymouth"

# Écran de connexion (slick-greeter) : fond Omint à la place du fond Mint.
mkdir -p /usr/share/backgrounds/omint
cp "$B/theme-omint/backgrounds/1-omint-sombre.jpg" /usr/share/backgrounds/omint/login.jpg
cat > /etc/lightdm/slick-greeter.conf <<'EOF'
[Greeter]
background=/usr/share/backgrounds/omint/login.jpg
draw-user-backgrounds=false
EOF
# Thème par défaut « Omint » (palette verte, fonds d'écran) : modèle de tout nouvel utilisateur,
# appliqué au premier démarrage à la place de Tokyo Night (couche Mint de l'image seulement).
rm -rf /etc/skel/.config/omarchy/themes /etc/skel/.config/omarchy/backgrounds   # relancer provision ne doit rien laisser d'ancien
install -d /etc/skel/.config/omarchy/themes
cp -a "$B/theme-omint" /etc/skel/.config/omarchy/themes/omint
sed -i 's/Tokyo Night/Omint/g' /opt/omarchy/bin/omarchy-provision-first-run
grep -q 'omarchy-theme-set "Omint"' /opt/omarchy/bin/omarchy-provision-first-run

# 7b. Aucune trace de la machine de build dans /opt/omarchy (copié d'une machine personnelle).
python3 -I - <<'PY'
import re
p = "/opt/omarchy/quickshell/0.3.1/bin/quickshell"
b = open(p, "rb").read()
# chemins de compilation /home/<utilisateur>/omarchy-mint/ : même longueur, nom neutre
b2 = re.sub(rb"/home/([a-z_][a-z0-9_-]*)/omarchy-mint/", lambda m: b"/home/" + b"x" * len(m.group(1)) + b"/omarchy-mint/", b)
open(p, "wb").write(b2)
print("quickshell : %d chemins de compilation neutralisés" % len(re.findall(rb"/home/[a-z_][a-z0-9_-]*/omarchy-mint/", b)))
PY
sed -i '10s/(choix de [A-Za-z]*, /(choix du mainteneur, /' /opt/omarchy/bin/omarchy-update
chown -R root:root /usr/share/fonts/truetype/JetBrainsMonoNerd /etc/skel

# 8. Nettoyage : rien de la machine de build ne reste dans l'image.
apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* /root/.cache /root/.bash_history
