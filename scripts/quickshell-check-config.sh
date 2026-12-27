#!/bin/bash
# Contrôles de la configuration CMake de quickshell, avant ninja.
# Lecture seule : aucun fichier objet n'est produit. Le contrôle de l'en-tête
# précompilé se fait en PRÉTRAITEMENT seul (g++ -E -H vers /dev/null).
#
# Code de sortie 0 si tous les contrôles bloquants passent.

set -uo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

B="$OMM_ROOT/build/quickshell-build"
C="$B/CMakeCache.txt"
QT_PREFIX="$OMM_PREFIX/qt/$QT_VERSION"
QS_PREFIX="$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}"
WL_SHIM="$OMM_ROOT/patches/wayland-headers"
fail=0
check() { if eval "$2"; then ok "$1"; else warn "ÉCHEC : $1"; fail=1; fi; }
cache() { grep -E "^$1:" "$C" | cut -d= -f2-; }

[[ -f $C ]] || die "Pas de configuration dans $B"

echo "== 1. Qt6*_DIR"
all=$(grep -E '^Qt6[A-Za-z0-9]*_DIR:' "$C")
n_all=$(echo "$all" | wc -l)
n_opt=$(echo "$all" | grep -c "=$QT_PREFIX/lib/cmake/")
n_nf=$(echo "$all" | grep -c 'NOTFOUND')
echo "   $n_all au total, $n_opt → $QT_PREFIX, $n_nf introuvable(s) : $(echo "$all" | grep NOTFOUND | cut -d: -f1 | tr '\n' ' ')"
check "aucun Qt6*_DIR ailleurs que $QT_PREFIX (hors facultatif introuvable)" \
  '[[ $(echo "$all" | grep -v NOTFOUND | grep -vc "=$QT_PREFIX/lib/cmake/") -eq 0 ]]'
check "seul facultatif introuvable : Qt6QmlCompilerPlusPrivateTools (qmlsc commercial)" \
  '[[ $n_nf -eq 0 || $(echo "$all" | grep NOTFOUND | cut -d: -f1) == Qt6QmlCompilerPlusPrivateTools_DIR ]]'

echo "== 2. Absence de Qt système"
sysrefs=$(grep -rlE '/usr/lib/x86_64-linux-gnu/(cmake/Qt6|libQt6|qt6/)|/usr/include/x86_64-linux-gnu/qt6|/usr/lib/qt6' "$B" 2>/dev/null)
check "aucune référence à un Qt système dans $B" '[[ -z $sysrefs ]]'
[[ -z $sysrefs ]] || echo "$sysrefs" | head -5 | sed 's/^/   /'

echo "== 3. Compilateur"
echo "   C++ : $(cache CMAKE_CXX_COMPILER) ($(grep -h 'CMAKE_CXX_COMPILER_VERSION ' "$B"/CMakeFiles/*/CMakeCXXCompiler.cmake | grep -oE '[0-9.]+'))"
echo "   C   : $(cache CMAKE_C_COMPILER)"
echo "   type : $(cache CMAKE_BUILD_TYPE)"
check "compilateur /usr/bin/g++" '[[ $(cache CMAKE_CXX_COMPILER) == /usr/bin/g++ ]]'

echo "== 4. Options quickshell"
for o in CRASH_HANDLER USE_JEMALLOC SERVICE_PAM SERVICE_POLKIT SERVICE_PIPEWIRE WAYLAND WAYLAND_SESSION_LOCK \
         WAYLAND_WLR_LAYERSHELL HYPRLAND HYPRLAND_IPC HYPRLAND_GLOBAL_SHORTCUTS HYPRLAND_FOCUS_GRAB \
         BLUETOOTH NETWORK SERVICE_UPOWER SERVICE_NOTIFICATIONS SERVICE_STATUS_NOTIFIER SERVICE_MPRIS SOCKETS; do
  v=$(cache "$o")
  printf '   %-28s %s\n' "$o" "$v"
  [[ $v == ON ]] || { warn "ÉCHEC : $o=$v"; fail=1; }
done
echo "   DISTRIBUTOR = $(cache DISTRIBUTOR) ; GIT_REVISION = $(cache GIT_REVISION)"

echo "== 5. cpptrace / libdwarf"
for d in CPPTRACE_GET_SYMBOLS_WITH_LIBDWARF CPPTRACE_UNWIND_WITH_LIBUNWIND CPPTRACE_DEMANGLE_WITH_CXXABI; do
  check "définition effective -D$d" "grep -q -- '-D$d' '$B/build.ninja'"
done
echo "   VENDOR_CPPTRACE=$(cache VENDOR_CPPTRACE) CPPTRACE_USE_EXTERNAL_ZSTD=$(cache CPPTRACE_USE_EXTERNAL_ZSTD) libunwind $(cache LIBUNWIND_VERSION)"

echo "== 6. Hors réseau"
check "FETCHCONTENT_FULLY_DISCONNECTED=ON" '[[ $(cache FETCHCONTENT_FULLY_DISCONNECTED) == ON ]]'
check "aucun dossier de sources téléchargées dans _deps" \
  '[[ -z $(find "$B/_deps" -maxdepth 1 \( -name "*-src" -o -name "*-subbuild" \) 2>/dev/null) ]]'
check "aucune commande de téléchargement dans build.ninja" \
  '! grep -E "^ *(COMMAND|command) *=.*(git clone|git fetch|curl |wget )" "$B/build.ninja" >/dev/null'

echo "== 7. Sources épinglées"
for pair in "quickshell-${QUICKSHELL_TAG}:$QUICKSHELL_COMMIT" "cpptrace-${CPPTRACE_TAG}:$CPPTRACE_COMMIT" "libdwarf-lite-${LIBDWARF_COMMIT:0:7}:$LIBDWARF_COMMIT"; do
  d="$OMM_ROOT/build/${pair%%:*}"; want="${pair#*:}"
  check "${pair%%:*} au commit $want, arbre intact" \
    "[[ \$(git -C '$d' rev-parse HEAD) == $want && -z \$(git -C '$d' status --porcelain --ignored) ]]"
done
check "FETCHCONTENT_SOURCE_DIR_CPPTRACE = sources vérifiées" \
  '[[ $(cache FETCHCONTENT_SOURCE_DIR_CPPTRACE) == $OMM_ROOT/build/cpptrace-$CPPTRACE_TAG ]]'
check "FETCHCONTENT_SOURCE_DIR_LIBDWARF = sources vérifiées" \
  '[[ $(cache FETCHCONTENT_SOURCE_DIR_LIBDWARF) == $OMM_ROOT/build/libdwarf-lite-${LIBDWARF_COMMIT:0:7} ]]'

echo "== 8. Préfixe d'installation"
check "CMAKE_INSTALL_PREFIX = $QS_PREFIX" '[[ $(cache CMAKE_INSTALL_PREFIX) == $QS_PREFIX ]]'
outside=$(grep -rhoE 'DESTINATION "[^"]+"' $(find "$B" -name cmake_install.cmake) | grep -vE "\"(\\\$\{CMAKE_INSTALL_PREFIX\}|$QS_PREFIX)" | sort -u)
check "toutes les destinations d'installation dans le préfixe" '[[ -z $outside ]]'

echo "== 9. RUNPATH"
echo "   compilation : $(grep -oE -- '-Wl,-rpath,[^ ]+' "$B/build.ninja" | sort -u | tr '\n' ' ')"
echo "   installation CMake : $(grep -A3 'RPATH_CHANGE' "$B/src/cmake_install.cmake" | grep -oE 'NEW_RPATH "[^"]+"')"
echo "   → réécrit en $QT_PREFIX/lib par install.sh --step quickshell (file(RPATH_SET) + readelf)"
check "RPATH de compilation = $QT_PREFIX/lib uniquement" \
  '[[ $(grep -oE -- "-Wl,-rpath,[^ ]+" "$B/build.ninja" | sort -u | sed "s/-Wl,-rpath,//; s/:*\$//") == "$QT_PREFIX/lib" ]]'

echo "== 10. Correctif d'en-têtes Wayland dans les options"
check "CMAKE_CXX_FLAGS contient -I$WL_SHIM" '[[ $(cache CMAKE_CXX_FLAGS) == *"-I$WL_SHIM"* ]]'
check "CMAKE_C_FLAGS contient -I$WL_SHIM" '[[ $(cache CMAKE_C_FLAGS) == *"-I$WL_SHIM"* ]]'
n_cxx=$(grep -cE '^build [^ ]+\.o: CXX_COMPILER' "$B/build.ninja")
n_flags=$(awk '/^build [^ ]+\.o: CXX_COMPILER/{f=1; next} f && /^  FLAGS =/{ if (index($0, "-I'"$WL_SHIM"'")) c++; f=0 } END{print c+0}' "$B/build.ninja")
echo "   unités C++ : $n_cxx ; dont FLAGS avec le correctif : $n_flags"
check "le correctif est présent pour toutes les unités C++" '[[ $n_cxx -gt 0 && $n_cxx -eq $n_flags ]]'

echo "== 11. En-têtes précompilés et unité en échec (prétraitement -M -MG seul, aucun fichier produit)"
# -MG : les en-têtes générés par la compilation (wayland-scanner) n'existent pas
# encore ; ils sont listés comme futurs fichiers et l'analyse continue.
# Liste exacte des en-têtes lus (g++ -M -E), comme le ferait la compilation.
deps_of() {
  local target="$1" cmd
  cmd=$(cd "$B" && ninja -t commands "$target" 2>/dev/null | tail -1)
  [[ -n $cmd ]] || return 1
  (cd "$B" && eval "$(echo "$cmd" | sed 's/ -o [^ ]*/ -MF \/dev\/stdout/; s/ -MD -MT [^ ]* -MF [^ ]*//; s/ -c / -M -MG -E /')" 2>/dev/null) |
    tr ' \\' '\n\n' | grep -v '^$' | sort -u
}
# Règle pour toute unité : ne jamais lire l'en-tête de protocole de libwayland 1.22.
wl_ok() { ! echo "$1" | grep -q '^/usr/include/wayland-client-protocol.h$'; }
# Règle en plus pour le PCH Wayland : passer par le correctif, puis la copie Qt.
wl_via_shim() {
  echo "$1" | grep -q "^$WL_SHIM/wayland-client.h$" &&
  echo "$1" | grep -q "^$WL_SHIM/wayland-client-protocol.h$" &&
  echo "$1" | grep -q 'QtWaylandClient/private/wayland-wayland-client-protocol.h$'
}
pch_n=0 pch_wl=0 pch_bad=0
while IFS= read -r gch; do
  pch_n=$((pch_n + 1))
  d=$(deps_of "$gch") || { warn "PCH $gch : commande introuvable"; pch_bad=$((pch_bad + 1)); continue; }
  if echo "$d" | grep -q 'wayland-client'; then
    pch_wl=$((pch_wl + 1))
    echo "   PCH Wayland : $gch"
    echo "$d" | grep -E 'wayland' | grep -v 'CMakeFiles' | sed "s|$OMM_ROOT|~/omarchy-mint|; s|$QT_PREFIX|<Qt>|; s/^/       lit : /"
  fi
  wl_ok "$d" || { warn "PCH $gch lit /usr/include/wayland-client-protocol.h"; pch_bad=$((pch_bad + 1)); }
  if echo "$d" | grep -q 'wayland-client'; then
    wl_via_shim "$d" || { warn "PCH $gch n'utilise pas le correctif"; pch_bad=$((pch_bad + 1)); }
  fi
done < <(cd "$B" && ninja -t targets all 2>/dev/null | grep -oE '^[^:]+cmake_pch\.hxx\.gch' | sort -u)
echo "   PCH examinés : $pch_n, dont $pch_wl incluant Wayland"
check "aucun PCH ne lit /usr/include/wayland-client-protocol.h ; les PCH Wayland lisent le correctif puis la copie Qt" \
  '[[ $pch_n -gt 0 && $pch_wl -gt 0 && $pch_bad -eq 0 ]]'
failed_tu=src/wayland/wlr_layershell/CMakeFiles/quickshell-wayland-layershell.dir/shell_integration.cpp.o
d=$(deps_of "$failed_tu")
echo "   shell_integration.cpp :"
echo "$d" | grep -E 'wayland' | grep -v 'CMakeFiles' | sed "s|$OMM_ROOT|~/omarchy-mint|; s|$QT_PREFIX|<Qt>|; s/^/       lit : /"
check "shell_integration.cpp (échec précédent) : lit la copie Qt, jamais /usr/include/wayland-client-protocol.h" '[[ -n $d ]] && wl_ok "$d" && echo "$d" | grep -q "QtWaylandClient/private/wayland-wayland-client-protocol.h$"'

echo "== 12. Rien de compilé"
check "aucun fichier objet ni binaire" '[[ -z $(find "$B" -name "*.o" -o -name "*.gch" | head -1) && ! -e $B/src/quickshell ]]'

echo
if (( fail == 0 )); then ok "Tous les contrôles bloquants sont conformes."; else warn "Au moins un contrôle a échoué."; fi
exit "$fail"
