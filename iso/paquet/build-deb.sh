#!/bin/bash
# Construit omint-tools_VERSION_all.deb : outils propres à Omint, clé et source du dépôt APT.
# Installé par l'ISO (provision.sh) et mis à jour ensuite par le Gestionnaire de mises à jour.
#   build-deb.sh DOSSIER_SORTIE     (CLE=fichier.asc et VERSION=… pour un essai)
# Chemins /usr/local et /opt/omarchy : ceux des ISO déjà installées, que le paquet doit remplacer.
set -euo pipefail
I=$(cd "$(dirname "$0")/.." && pwd); P=$I/paquet
OUT=$(realpath "${1:?dossier de sortie}")
CLE=${CLE:-$P/omint-archive-keyring.asc}
VERSION=${VERSION:-$(cat "$P/version")}
grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$CLE"
! grep -q 'PRIVATE KEY' "$CLE"
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
chmod 0755 "$D"; umask 022
B=$D/usr/local/bin; S=$D/usr/local/share

PREFIX=$D/usr/local sh "$I/odysseus/install.sh" >/dev/null
sed -i "s#$D##g" "$B/odysseus" "$S/applications/io.github.odysseus.Odysseus.desktop" "$S/dbus-1/services/io.github.odysseus.Odysseus.service"
rm -f "$S/applications/mimeinfo.cache" "$S/icons/hicolor/icon-theme.cache"
install -D -m 0644 "$I/odysseus/LICENSE" "$D/usr/share/doc/odysseus/LICENSE"

install -m 0755 "$I"/scratchpad/omint-scratchpad-{status,couleur,sortir} "$I/stockage/omint-stockage" \
  "$I"/capture/{gpu-screen-recorder,tensaku-edit} "$I"/clavier/omarchy-{clavier,ecrans} \
  "$I/bienvenue/omint-bienvenue" "$I/flatpak/omint-flatpak-sync" "$B/"
install -m 0644 "$I/clavier/omarchy-ecrans.desktop" "$I/bienvenue/omint-bienvenue.desktop" "$S/applications/"
install -m 0644 "$I/stockage/org.freedesktop.FileManager1.service" "$S/dbus-1/services/"
install -D -m 0644 "$I/stockage/LICENSE" "$D/usr/share/doc/omint-stockage/LICENSE"

U=$D/etc/systemd/user
install -d "$U/default.target.wants" "$U/graphical-session.target.wants"
install -m 0644 "$I"/flatpak/omint-flatpak-sync.{path,service} "$P/omint-stockage.service" "$U/"
ln -s ../omint-flatpak-sync.path ../omint-flatpak-sync.service "$U/default.target.wants/"
ln -s ../omint-stockage.service "$U/graphical-session.target.wants/"
install -d "$D/usr/lib/environment.d"
echo 'OMARCHY_OCR_LANGS=fra+eng' >"$D/usr/lib/environment.d/90-omint.conf"

install -d "$D/opt/omarchy/bin"
install -m 0755 "$I"/overlay-bin/* "$D/opt/omarchy/bin/"

install -D -m 0644 "$CLE" "$D/usr/share/keyrings/omint-archive-keyring.asc"
install -D -m 0644 "$P/omint.sources" "$D/etc/apt/sources.list.d/omint.sources"

install -d "$D/DEBIAN"
install -m 0755 "$P/postinst" "$D/DEBIAN/postinst"
cat >"$D/DEBIAN/control" <<C
Package: omint-tools
Version: $VERSION
Architecture: all
Section: misc
Priority: optional
Maintainer: Omint <omint@users.noreply.github.com>
Homepage: https://omint.loisy.fr/
Installed-Size: $(du -sk --exclude=DEBIAN "$D" | cut -f1)
Depends: $(grep -v '^#' "$P/depends" | paste -sd, | sed 's/,/, /g')
Description: Outils d'Omint et accès à ses mises à jour
 Gestionnaire de fichiers Odysseus, notifications des clés USB, captures et
 enregistrement d'écran, clavier visuel, réglage des écrans, écran de bienvenue.
 Contient aussi la clé et l'adresse du dépôt APT d'Omint.
C
if grep -rlaF -e "$D" "$D" | grep .; then echo "ERREUR : chemin de construction dans le paquet" >&2; exit 1; fi
# LEAK_PATTERN : motif (regex étendue) à ne jamais retrouver dans le paquet, par défaut l'utilisateur qui construit.
if grep -rlaiE -e "${LEAK_PATTERN:-${SUDO_USER:-$USER}}" "$D" | grep .; then echo "ERREUR : donnée personnelle dans le paquet" >&2; exit 1; fi
dpkg-deb --root-owner-group -Zxz --build "$D" "$OUT/omint-tools_${VERSION}_all.deb"
