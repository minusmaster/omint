#!/bin/bash
# Étape 3d — staging de quickshell (UTILISATEUR NORMAL, jamais root).
#
# Prépare dans build/quickshell-stage/ l'arbre exact qui sera installé dans
# /opt/omarchy/quickshell/<version>, et le vérifie entièrement. L'étape root
# (install.sh --step quickshell) ne fera ensuite que copier cet arbre vérifié,
# fixer propriétaire et droits, journaliser et déplacer.
#
#  1. vérifie le binaire compilé (QUICKSHELL_BUILD_SHA256) ;
#  2. cmake --install dans un DESTDIR du staging ; vérifie qu'aucun fichier n'est
#     sorti du préfixe ;
#  3. sélection : bin/quickshell, bin/qs (lien relatif), lib/qml/ — rien d'autre ;
#  4. strip --strip-debug (table des symboles conservée) ;
#  5. RUNPATH réécrit en exactement /opt/omarchy/qt/<QT_VERSION>/lib (fichier CMake,
#     file(RPATH_SET)) ; contrôle readelf et ldd ;
#  6. détection de tout fichier de développement ou inattendu ;
#  7. droits finaux ; empreinte du binaire final (QUICKSHELL_STAGED_SHA256) ;
#  8. manifeste attendu, propriétaire root:root (QUICKSHELL_STAGE_MANIFEST_SHA256).
# Les empreintes 7 et 8 sont épinglées dans versions.env au premier passage, puis
# exigées à l'identique.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

VERSION="${QUICKSHELL_TAG#v}"
TARGET_REL="opt/omarchy/quickshell/$VERSION"   # chemin d'installation réel, sans /
BUILD="$OMM_ROOT/build/quickshell-build"
STAGE="$OMM_ROOT/build/quickshell-stage"
TREE="$STAGE/tree"
MANIFEST="$STAGE/quickshell-$VERSION.manifest"
WANT_RPATH="$OMM_QT_PREFIX/lib"
VERSIONS="$OMM_ROOT/versions.env"

pin_or_check() {
  local var="$1" value="$2" label="$3" current
  current=$(grep -E "^$var=" "$VERSIONS" | cut -d'"' -f2)
  if [[ -z $current ]]; then
    sed -i "s|^$var=\"\"$|$var=\"$value\"|" "$VERSIONS"
    grep -q "^$var=\"$value\"$" "$VERSIONS" || die "Échec de l'épinglage de $var"
    ok "$label : $value (épinglé dans versions.env)"
  elif [[ $current == "$value" ]]; then
    ok "$label : $value (conforme à l'épinglage)"
  else
    die "$label NON CONFORME : obtenu $value, épinglé $current"
  fi
}

# 1. Binaire compilé
[[ -x $BUILD/src/quickshell ]] || die "Binaire compilé absent : $BUILD/src/quickshell"
got=$(sha256sum < "$BUILD/src/quickshell" | cut -d' ' -f1)
[[ $got == "$QUICKSHELL_BUILD_SHA256" ]] ||
  die "Le binaire compilé ($got) n'est pas celui contrôlé ($QUICKSHELL_BUILD_SHA256)"
ok "Binaire compilé conforme : $got"

# 2. cmake --install dans un DESTDIR du staging (utilisateur)
rm -rf "$STAGE"
mkdir -p "$STAGE"
DESTDIR="$STAGE/destdir" cmake --install "$BUILD" > "$STAGE/cmake-install.log"
# cmake --install écrit install_manifest.txt dans le dossier de compilation : on
# le garde avec le staging et on le retire du dossier de compilation.
mv "$BUILD/install_manifest.txt" "$STAGE/cmake-install_manifest.txt"
outside=$(cd "$STAGE/destdir" && find . -mindepth 1 \( -type f -o -type l \) | grep -v "^\./$TARGET_REL/" || true)
[[ -z $outside ]] || die "cmake --install a produit des fichiers hors du préfixe : $outside"
ok "cmake --install : $(grep -c . "$STAGE/cmake-install_manifest.txt") fichiers, tous dans le préfixe"
STAGED="$STAGE/destdir/$TARGET_REL"

# 3. Sélection
mkdir -p "$TREE/bin" "$TREE/lib"
cp -a "$STAGED/bin/quickshell" "$TREE/bin/quickshell"
ln -s quickshell "$TREE/bin/qs"
cp -a "$STAGED/lib/qml" "$TREE/lib/qml"
ok "Sélection : bin/quickshell, bin/qs -> quickshell, lib/qml/"

# 4. strip
strip --strip-debug "$TREE/bin/quickshell"
ok "strip --strip-debug : $(stat -c %s "$STAGED/bin/quickshell") → $(stat -c %s "$TREE/bin/quickshell") octets, $(nm "$TREE/bin/quickshell" | wc -l) symboles conservés"

# 5. RUNPATH exact (fichier CMake réel : cmake -P ne sait pas lire /dev/stdin)
printf '%s\n' 'file(RPATH_SET FILE "${F}" NEW_RPATH "${R}")' > "$STAGE/rpath-set.cmake"
cmake -DF="$TREE/bin/quickshell" -DR="$WANT_RPATH" -P "$STAGE/rpath-set.cmake" > /dev/null
dyn=$(LC_ALL=C readelf -d "$TREE/bin/quickshell")
paths=$(echo "$dyn" | grep -E '\((RUNPATH|RPATH)\)' || true)
[[ $(echo "$paths" | grep -c .) -eq 1 ]] || die "Il doit y avoir exactement une entrée RUNPATH/RPATH : $paths"
[[ $paths =~ \(RUNPATH\)\ +Library\ runpath:\ \[(.*)\]$ ]] || die "Entrée inattendue (RUNPATH attendu) : $paths"
[[ ${BASH_REMATCH[1]} == "$WANT_RPATH" ]] || die "RUNPATH '${BASH_REMATCH[1]}' ≠ '$WANT_RPATH'"
ok "readelf : RUNPATH [${BASH_REMATCH[1]}] (entrée unique, sans \$ORIGIN)"

lddout=$(env -i PATH=/usr/bin:/bin ldd "$TREE/bin/quickshell")
! echo "$lddout" | grep -q 'not found' || die "ldd : bibliothèque introuvable"
qtlibs=$(echo "$lddout" | grep -E 'libQt6|libicu')
[[ -n $qtlibs ]] || die "ldd : aucune bibliothèque Qt"
! echo "$qtlibs" | grep -vq "=> $WANT_RPATH/" || die "ldd : bibliothèque Qt/ICU hors de $WANT_RPATH"
ok "ldd : $(echo "$qtlibs" | wc -l) bibliothèques Qt/ICU, toutes dans $WANT_RPATH"

# 6. Contenu exact : bin/quickshell, bin/qs, lib/qml/** et rien d'autre
unexpected=$(cd "$TREE" && find . -mindepth 1 | grep -vE '^\./(bin|bin/quickshell|bin/qs|lib|lib/qml(/.*)?)$' || true)
[[ -z $unexpected ]] || die "Éléments inattendus dans l'arbre : $unexpected"
dev=$(find "$TREE" \( -name '*.a' -o -name '*.so*' -o -name '*.h' -o -name '*.hpp' -o -name '*.pc' \
  -o -name '*.cmake' -o -path '*/include*' -o -path '*/pkgconfig*' -o -path '*/share*' \) | head -5)
[[ -z $dev ]] || die "Fichiers de développement ou inattendus : $dev"
[[ $(readlink "$TREE/bin/qs") == quickshell ]] || die "bin/qs doit pointer vers « quickshell »"
ok "Contenu : uniquement bin/quickshell, bin/qs, lib/qml/ (aucun .a, .so, en-tête, pkg-config, CMake, share/)"

# 7. Droits finaux et empreinte du binaire final
chmod -R u+rwX,go+rX,go-w "$TREE"
pin_or_check QUICKSHELL_STAGED_SHA256 "$(sha256sum < "$TREE/bin/quickshell" | cut -d' ' -f1)" "Binaire final (après strip + RUNPATH)"

# 8. Manifeste attendu une fois installé en root:root
manifest_full "$TREE" root:root > "$MANIFEST"
pin_or_check QUICKSHELL_STAGE_MANIFEST_SHA256 "$(sha256sum < "$MANIFEST" | cut -d' ' -f1)" "Manifeste attendu"
ok "Staging prêt : $TREE ($(du -sh "$TREE" | cut -f1), $(grep -c '^f ' "$MANIFEST") fichiers, $(grep -c '^l ' "$MANIFEST") lien, $(grep -c '^d ' "$MANIFEST") dossiers)"
