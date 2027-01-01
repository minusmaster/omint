#!/bin/bash
# Publie omint-tools dans le dépôt APT signé d'Omint. À lancer depuis le poste qui détient la clé.
#   publier.sh             construit, signe et vérifie dans build/apt (rien n'est envoyé)
#   publier.sh --envoyer   puis envoie sur le serveur
# Clé privée : trousseau séparé (GNUPGHOME ci-dessous), avec phrase de passe, jamais sur le serveur.
set -euo pipefail
P=$(cd "$(dirname "$0")" && pwd)
export GNUPGHOME=${GNUPGHOME_OMINT:-$HOME/.local/share/omint-cle}
CLE=${CLE:-$P/omint-archive-keyring.asc}; export CLE
A=${DEPOT:-$P/../../build/apt}
DEST=${DEST:?DEST=utilisateur@serveur:/chemin/files/apt/ à définir}
VERSION=${VERSION:-$(cat "$P/version")}; export VERSION
mkdir -p "$A/pool"; A=$(realpath "$A")
deb=omint-tools_${VERSION}_all.deb
# Une version publiée ne change jamais : apt ne verrait pas la différence, ou refuserait l'empreinte.
if [[ -e $A/pool/$deb ]]; then
  echo "Version $VERSION déjà construite : dépôt signé de nouveau sans changer le paquet (sinon, augmenter paquet/version)."
else
  if [[ ${1:-} == --envoyer ]] && ssh "${DEST%%:*}" test -e "${DEST#*:}pool/$deb"; then
    echo "ERREUR : $VERSION est déjà en ligne, augmenter paquet/version." >&2; exit 1
  fi
  "$P/build-deb.sh" "$A/pool"
fi
ln -sfn "pool/$deb" "$A/omint-tools.deb"     # adresse fixe pour la première installation
cd "$A"
apt-ftparchive packages pool >Packages
gzip -9nkf Packages
rm -f InRelease Release
apt-ftparchive -o APT::FTPArchive::Release::Origin=Omint -o APT::FTPArchive::Release::Label=Omint \
  -o APT::FTPArchive::Release::Suite=omint -o APT::FTPArchive::Release::Codename=omint release . >"$A.Release"
fpr=$(gpg --batch --show-keys --with-colons "$CLE" | awk -F: '$1=="fpr"{print $10; exit}')
gpg --yes --local-user "$fpr" --digest-algo SHA512 --clearsign -o InRelease "$A.Release"
rm -f "$A.Release"
gpg --batch --yes --dearmor -o "$A.gpg" "$CLE"      # gpgv ne lit pas un trousseau par un tube
gpgv --quiet --keyring "$A.gpg" InRelease
rm -f "$A.gpg"
echo "Dépôt prêt : $A"
if [[ ${1:-} == --envoyer ]]; then
  # Paquets d'abord, index signé en dernier : un client ne voit jamais un index sans ses fichiers.
  rsync -rltv --chmod=D755,F644 pool omint-tools.deb "$DEST"
  rsync -tv --chmod=F644 Packages Packages.gz InRelease "$DEST"
  curl -fsS https://omint.loisy.fr/files/apt/InRelease | cmp - InRelease
  echo "En ligne et identique."
fi
