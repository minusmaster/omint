#!/bin/bash
# Étape 2a — téléchargement et vérification des archives Qt (sans root).
#
# Pour chaque archive de QT_ARCHIVES (versions.env) :
#   1. récupère le .sha1 directement sur download.qt.io (aucune redirection
#      acceptée : l'empreinte vient du serveur officiel, pas d'un miroir) ;
#   2. exige qu'il soit égal au SHA-1 officiel épinglé dans versions.env ;
#   3. télécharge l'archive (download.qt.io redirige vers un miroir HTTPS) ;
#   4. exige que son SHA-1 soit égal au SHA-1 officiel → sinon arrêt immédiat ;
#   5. calcule son SHA-256 : l'épingle dans versions.env s'il est vide,
#      sinon exige qu'il soit identique → sinon arrêt immédiat.
# Idempotent : une archive déjà présente et conforme n'est pas retéléchargée.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

dl="$OMM_ROOT/build/qt-dl/$QT_VERSION"
mkdir -p "$dl"
versions="$OMM_ROOT/versions.env"

fetch_official_sha1() {
  curl -sf --proto '=https' --tlsv1.2 --max-redirs 0 --retry 3 "$1.sha1" | awk '{print $1}'
}

pin_sha256() {
  local file="$1" sha256="$2"
  # Remplace uniquement le 4e champ vide de la ligne de cette archive.
  sed -i "s#^\(  \"[^|]*|$file|[0-9a-f]\{40\}|\)\"\$#\1$sha256\"#" "$versions"
  grep -q "|$file|[0-9a-f]\{40\}|$sha256\"" "$versions" || die "Échec de l'épinglage SHA-256 de $file"
}

count=0
for entry in "${QT_ARCHIVES[@]}"; do
  IFS='|' read -r dir file sha1_pinned sha256_pinned <<< "$entry"
  url="$QT_REPO_BASE/$dir/$file"
  dest="$dl/$file"
  count=$((count + 1))
  echo
  info "[$count/${#QT_ARCHIVES[@]}] $file"

  sha1_live=$(fetch_official_sha1 "$url") || die "Impossible de lire $url.sha1 sur download.qt.io"
  [[ $sha1_live =~ ^[0-9a-f]{40}$ ]] || die "SHA-1 officiel illisible : '$sha1_live'"
  [[ $sha1_live == "$sha1_pinned" ]] ||
    die "Le SHA-1 publié ($sha1_live) diffère de celui épinglé ($sha1_pinned) : archive republiée ? Arrêt."
  ok "SHA-1 officiel (download.qt.io) = SHA-1 épinglé : $sha1_pinned"

  if [[ -f $dest ]] && [[ $(sha1sum < "$dest" | cut -d' ' -f1) == "$sha1_pinned" ]]; then
    skip "Archive déjà téléchargée"
  else
    rm -f "$dest" "$dest.part"
    curl -f --proto '=https' --proto-redir '=https' --tlsv1.2 -L --retry 3 \
      -w '       source effective : %{url_effective}\n' -o "$dest.part" "$url"
    mv "$dest.part" "$dest"
  fi

  sha1_file=$(sha1sum < "$dest" | cut -d' ' -f1)
  if [[ $sha1_file != "$sha1_pinned" ]]; then
    mv "$dest" "$dest.REJETE"
    die "SHA-1 NON CONFORME pour $file : obtenu $sha1_file, attendu $sha1_pinned. Archive mise à l'écart (.REJETE). Arrêt."
  fi
  ok "SHA-1 de l'archive conforme : $sha1_file"

  sha256_file=$(sha256sum < "$dest" | cut -d' ' -f1)
  if [[ -z $sha256_pinned ]]; then
    pin_sha256 "$file" "$sha256_file"
    ok "SHA-256 calculé et épinglé : $sha256_file"
  elif [[ $sha256_file == "$sha256_pinned" ]]; then
    ok "SHA-256 conforme à l'épinglage : $sha256_file"
  else
    die "SHA-256 NON CONFORME pour $file : obtenu $sha256_file, épinglé $sha256_pinned. Arrêt."
  fi
  printf '       taille : %s octets\n' "$(stat -c %s "$dest")"
done

echo
ok "${#QT_ARCHIVES[@]} archives vérifiées dans $dl ($(du -sh "$dl" | cut -f1))"
