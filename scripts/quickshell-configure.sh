#!/bin/bash
# Étape 3b — configuration CMake de quickshell (sans root, sans compilation).
#
# - vérifie que les sources (quickshell, cpptrace, libdwarf-lite) sont exactement
#   les commits épinglés dans versions.env, sans aucune modification locale ;
# - repart d'un dossier de compilation vide ;
# - nettoie l'environnement de toute variable Qt/CMake/pkg-config héritée ;
# - lance CMake dans un espace de noms SANS RÉSEAU (unshare -rn) avec
#   FETCHCONTENT_FULLY_DISCONNECTED=ON : tout téléchargement échouerait ;
# - ajoute patches/wayland-headers en tête des chemins d'inclusion (adaptation
#   Mint 22.3 / libwayland 1.22, compilation seule, jamais installée).
# Ne lance PAS ninja.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

QT_PREFIX="$OMM_PREFIX/qt/$QT_VERSION"
QS_PREFIX="$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}"
SRC="$OMM_ROOT/build/quickshell-${QUICKSHELL_TAG}"
CPPTRACE_SRC="$OMM_ROOT/build/cpptrace-${CPPTRACE_TAG}"
LIBDWARF_SRC="$OMM_ROOT/build/libdwarf-lite-${LIBDWARF_COMMIT:0:7}"
BUILD="$OMM_ROOT/build/quickshell-build"
LOG="$OMM_ROOT/build/quickshell-configure.log"

check_source() {
  local dir="$1" commit="$2" name="$3" head
  [[ -d $dir/.git ]] || die "$name : sources absentes ($dir)"
  head=$(git -C "$dir" rev-parse HEAD)
  [[ $head == "$commit" ]] || die "$name : HEAD $head ≠ commit épinglé $commit"
  [[ -z $(git -C "$dir" status --porcelain --ignored) ]] ||
    die "$name : l'arbre source contient des fichiers modifiés ou ajoutés"
  ok "$name : commit $commit, arbre intact"
}

check_source "$SRC" "$QUICKSHELL_COMMIT" "quickshell ${QUICKSHELL_TAG}"
check_source "$CPPTRACE_SRC" "$CPPTRACE_COMMIT" "cpptrace ${CPPTRACE_TAG}"
check_source "$LIBDWARF_SRC" "$LIBDWARF_COMMIT" "libdwarf-lite"
grep -q "CPPTRACE_LIBDWARF_TAG \"$LIBDWARF_COMMIT\"" "$CPPTRACE_SRC/cmake/OptionVariables.cmake" ||
  die "cpptrace n'épingle pas libdwarf-lite $LIBDWARF_COMMIT"

[[ -x $QT_PREFIX/bin/qtpaths6 ]] || die "Qt $QT_VERSION absent de $QT_PREFIX"

# Adaptation Mint 22.3 / libwayland 1.22 (voir patches/wayland-headers/*.h et JOURNAL.md) :
# en tête des chemins d'inclusion, pour cette compilation seulement.
WL_SHIM="$OMM_ROOT/patches/wayland-headers"
QT_WL_PROTO="$QT_PREFIX/include/QtWaylandClient/$QT_VERSION/QtWaylandClient/private/wayland-wayland-client-protocol.h"
[[ -f $QT_WL_PROTO ]] || die "En-tête de protocole Wayland de Qt introuvable : $QT_WL_PROTO"
grep -qF "#include \"$QT_WL_PROTO\"" "$WL_SHIM/wayland-client-protocol.h" ||
  die "patches/wayland-headers/wayland-client-protocol.h ne pointe pas vers Qt $QT_VERSION : à mettre à jour"
grep -q 'wl_fixes' "$QT_WL_PROTO" || warn "La copie Qt ne déclare plus wl_fixes : le correctif est peut-être devenu inutile"
if grep -q 'wl_fixes' /usr/include/wayland-client-protocol.h; then
  warn "libwayland système déclare déjà wl_fixes : le correctif est peut-être devenu inutile"
fi
ok "Correctif d'en-têtes Wayland : $WL_SHIM → $QT_WL_PROTO"
for p in libjemalloc-dev libpolkit-agent-1-dev libcli11-dev libunwind-dev; do
  [[ $(dpkg-query -W -f '${db:Status-Abbrev}' "$p" 2>/dev/null) == "ii " ]] ||
    die "Dépendance absente : $p (lancer l'étape quickshell-deps)"
done

rm -rf "$BUILD"
mkdir -p "$BUILD"

info "Configuration CMake sans réseau (journal : $LOG)"
env -i \
  HOME="$HOME" USER="$USER" LANG=C.UTF-8 TERM="${TERM:-dumb}" \
  PATH=/usr/local/bin:/usr/bin:/bin \
  CC=/usr/bin/gcc CXX=/usr/bin/g++ \
  unshare -rn \
  cmake -S "$SRC" -B "$BUILD" -G Ninja \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DCMAKE_CXX_FLAGS="-I$WL_SHIM" \
    -DCMAKE_C_FLAGS="-I$WL_SHIM" \
    -DCMAKE_INSTALL_PREFIX="$QS_PREFIX" \
    -DCMAKE_PREFIX_PATH="$QT_PREFIX" \
    -DQt6_DIR="$QT_PREFIX/lib/cmake/Qt6" \
    -DCMAKE_INSTALL_RPATH="$QT_PREFIX/lib" \
    -DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF \
    -DINSTALL_QML_PREFIX=lib/qml \
    -DCRASH_HANDLER=ON \
    -DVENDOR_CPPTRACE=ON \
    -DCPPTRACE_USE_EXTERNAL_ZSTD=ON \
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DFETCHCONTENT_SOURCE_DIR_CPPTRACE="$CPPTRACE_SRC" \
    -DFETCHCONTENT_SOURCE_DIR_LIBDWARF="$LIBDWARF_SRC" \
    -DDISTRIBUTOR="omarchy-mint (Linux Mint 22.3)" \
    -DGIT_REVISION="$QUICKSHELL_COMMIT" \
  2>&1 | tee "$LOG"
status=${PIPESTATUS[0]}
(( status == 0 )) || die "CMake a échoué (code $status), voir $LOG"

# La configuration ne doit pas avoir modifié les sources vérifiées.
for d in "$SRC" "$CPPTRACE_SRC" "$LIBDWARF_SRC"; do
  [[ -z $(git -C "$d" status --porcelain --ignored) ]] || die "CMake a modifié l'arbre source $d"
done
ok "Configuration terminée. ninja n'a PAS été lancé."
