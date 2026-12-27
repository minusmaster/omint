#!/bin/bash
# omarchy-mint — portage de l'environnement Omarchy v4 sur Linux Mint 22.3.
#
# Usage :
#   ./install.sh --list                 liste les étapes et leur état
#   ./install.sh --step <étape>         exécute une étape (idempotent)
#
# Les étapes marquées [root] modifient le système et se lancent avec sudo :
#   sudo ./install.sh --step layout
# Chaque fichier ou dossier système créé est journalisé dans
# state/system-changes.tsv, que uninstall.sh utilise pour revenir en arrière.
#
# Règles tenues par toutes les étapes :
#   - ne jamais créer ~/.config/hypr/hyprland.lua ni modifier ~/.config/hypr ;
#   - ne jamais modifier /opt/omarchy/upstream/<tag> après son installation ;
#   - ne jamais toucher au Qt système, à Cinnamon, à gsettings, ni à LightDM hors des
#     entrées de session (étape session : ajout de la nôtre, détournement dpkg des autres) ;
#   - ne jamais écraser un fichier existant sans sauvegarde préalable.

set -euo pipefail
OMM_ROOT="$(cd "$(dirname "$0")" && pwd)"
source "$OMM_ROOT/lib/common.sh"
source "$OMM_ROOT/lib/manifests.sh"
source "$OMM_ROOT/lib/runtime-deps.sh"
source "$OMM_ROOT/lib/lightdm-sessions.sh"

# Les étapes, dans l'ordre. Format : nom|root ou user|description
STEPS=(
  "baseline|user|Étape 0 — sauvegarde de ~/.config/hypr et état initial"
  "layout|root|Étape 1 — arborescence /opt/omarchy"
  "upstream-stage|user|Étape 1 — récupération vérifiée d'Omarchy ${OMARCHY_TAG} dans build/"
  "qt-fetch|user|Étape 2 — téléchargement vérifié des archives Qt ${QT_VERSION} (scripts/qt-fetch.sh)"
  "qt|root|Étape 2 — Qt ${QT_VERSION} officiel isolé dans ${OMM_PREFIX}/qt/${QT_VERSION}"
  "quickshell-deps|root|Étape 3 — 6 paquets apt de compilation de quickshell (liste fermée)"
  "quickshell-build|user|Étape 3 — configuration + compilation de quickshell ${QUICKSHELL_TAG} (sans réseau)"
  "quickshell-stage|user|Étape 3 — staging vérifié de quickshell (DESTDIR, strip, RUNPATH, manifeste)"
  "quickshell|root|Étape 3 — installation de quickshell : copie de l'arbre vérifié dans ${OMM_PREFIX}/quickshell"
  "xdg-terminal-exec-fetch|user|Phase 5b — récupération vérifiée de xdg-terminal-exec ${XTE_TAG} dans build/"
  "xdg-terminal-exec|root|Phase 5b — xdg-terminal-exec ${XTE_TAG} seul dans ${OMM_PREFIX}/bin"
  "upstream-tree|user|Phase 5b — arbre upstream ${OMARCHY_TAG} extrait du commit, droits normalisés, manifeste"
  "upstream|root|Phase 5b — copie vérifiée de l'upstream dans ${OMM_PREFIX}/upstream/${OMARCHY_TAG}"
  "overlay-stage|user|Phase 5c-1 — couche Mint (overlay/bin, overlay/libexec, config) normalisée + manifeste"
  "overlay|root|Phase 5c-1 — couche Mint dans ${OMM_PREFIX}/{bin,libexec,config} (upstream intact)"
  "overlay-session-fix|root|Phase 5g — remplace SEULEMENT /opt/omarchy/libexec/omarchy-mint-session (correction 5f) + manifeste"
  "overlay-update|root|Phase 5h — mise à jour ciblée de la couche Mint (liste fermée OVERLAY_UPDATE_PATHS)"
  "config-terminal|user|Phase 5i — ~/.config/hyprland-xdg-terminals.list (foot pour la session Omarchy)"
  "uwsm|root|Phase 5a — uwsm, util-linux-extra, foot (+3 dépendances) depuis .deb vérifiés, preset fumon/foot-server"
  "runtime-deps|root|Phase 5j — udiskie (apt --no-install-recommends, liste fermée, sans notification-daemon)"
  "session|root|Phase 5k — LightDM : seule session Hyprland « Hyprland (Omarchy) » (entrées du paquet hyprland détournées)"
  "config|user|Phase 5c-2 — copie du modèle /opt/omarchy/config vers ~/.config/hypr-omarchy et ~/.config/omarchy"
  "pam|root|Phase 5m — /etc/pam.d/omarchy-lock-password (écran de verrouillage du shell ; pile common-auth de Mint)"
)

step_layout() {
  require_root
  local d created=0
  for d in "$OMM_PREFIX" "$OMM_PREFIX"/{qt,quickshell,upstream,bin,libexec}; do
    if [[ -d $d ]]; then
      skip "$d"
    else
      install -d -m 755 -o root -g root "$d"
      record_system_change mkdir "$d" "étape layout"
      ok "Créé $d"
      created=1
    fi
  done
  (( created )) || ok "Arborescence déjà en place"
}

step_upstream_stage() {
  require_not_root
  local dst="$OMM_ROOT/build/omarchy-${OMARCHY_TAG}"
  if [[ -d $dst/.git ]] && [[ $(git -C "$dst" rev-parse HEAD) == "$OMARCHY_COMMIT" ]]; then
    skip "Omarchy ${OMARCHY_TAG} déjà récupéré ($dst)"
  else
    rm -rf "$dst.tmp"
    info "Clonage de ${OMARCHY_REPO} (tag ${OMARCHY_TAG})"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$OMARCHY_TAG" "$OMARCHY_REPO" "$dst.tmp"
    local head
    head=$(git -C "$dst.tmp" rev-parse HEAD)
    [[ $head == "$OMARCHY_COMMIT" ]] ||
      die "Le tag ${OMARCHY_TAG} pointe sur $head au lieu de $OMARCHY_COMMIT : arrêt (tag déplacé ?)"
    [[ ! -e $dst ]] || mv "$dst" "$dst.old-$(timestamp)"
    mv "$dst.tmp" "$dst"
    ok "Omarchy ${OMARCHY_TAG} vérifié (commit $OMARCHY_COMMIT)"
  fi
  # Empreinte de l'arbre upstream : sert à prouver plus tard que la copie
  # installée dans /opt/omarchy/upstream n'a jamais été modifiée.
  manifest "$dst" | grep -v ' \./\.git' > "$OMM_STATE/upstream-${OMARCHY_TAG}.manifest"
  ok "Empreinte upstream : state/upstream-${OMARCHY_TAG}.manifest ($(grep -c '^f ' "$OMM_STATE/upstream-${OMARCHY_TAG}.manifest") fichiers)"
}

step_baseline() { "$OMM_ROOT/scripts/baseline-create.sh"; }

# Étape 2b — installation de Qt dans /opt/omarchy/qt/$QT_VERSION (root).
# Les archives doivent avoir été téléchargées et vérifiées par
# scripts/qt-fetch.sh (qui épingle leurs SHA-256). Elles sont recopiées dans
# une zone root puis revérifiées avant extraction.
# N'écrit RIEN dans /usr, /usr/local ou /etc, et ne lance pas ldconfig.
step_qt() {
  require_root
  local target="$OMM_PREFIX/qt/$QT_VERSION"
  local manifest_file="$OMM_PREFIX/qt/$QT_VERSION.manifest"
  local src="$OMM_ROOT/build/qt-dl/$QT_VERSION"

  # Zone de travail root, supprimée en fin d'étape (et reliquat éventuel
  # d'une exécution interrompue supprimé au lancement suivant).
  QT_WORK="$OMM_PREFIX/qt/.work-$QT_VERSION"
  if [[ -e $QT_WORK ]]; then
    rm -rf --one-file-system "$QT_WORK"
    ok "Reliquat de travail supprimé : $QT_WORK"
  fi

  if [[ -e $target ]]; then
    [[ -f $manifest_file ]] || die "$target existe sans manifeste : intervention manuelle requise"
    if diff -q "$manifest_file" <(manifest "$target") >/dev/null; then
      skip "Qt $QT_VERSION installé et conforme au manifeste"
      return 0
    fi
    die "$target existe mais diffère de son manifeste : rien n'est écrasé (intervention manuelle)"
  fi
  command -v 7z >/dev/null || die "7z introuvable (paquet 7zip)"

  local work="$QT_WORK"
  install -d -m 700 "$work/archives" "$work/tree"
  trap 'rm -rf --one-file-system "${QT_WORK:?}"' EXIT

  local entry dir file sha1 sha256 a
  for entry in "${QT_ARCHIVES[@]}"; do
    IFS='|' read -r dir file sha1 sha256 <<< "$entry"
    [[ -n $sha256 ]] || die "SHA-256 non épinglé pour $file : lancer d'abord scripts/qt-fetch.sh"
    [[ -f $src/$file ]] || die "Archive absente : $src/$file"
    a="$work/archives/$file"
    cp -- "$src/$file" "$a"
    [[ $(sha1sum < "$a" | cut -d' ' -f1) == "$sha1" ]] || die "SHA-1 non conforme (copie root) : $file"
    [[ $(sha256sum < "$a" | cut -d' ' -f1) == "$sha256" ]] || die "SHA-256 non conforme (copie root) : $file"
    ok "Vérifié (SHA-1 + SHA-256) : $file"
    if [[ $file == *icu-linux* ]]; then
      7z x -y -bso0 -bsp0 -o"$work/tree/lib" "$a"
    else
      7z x -y -bso0 -bsp0 -o"$work/tree" "$a"
    fi
  done

  # Aucun lien symbolique ne doit sortir de l'arbre.
  local l
  while IFS= read -r -d '' l; do
    [[ $(readlink -m "$l") == "$work/tree"/* ]] || die "Lien sortant de l'arbre Qt : $l -> $(readlink "$l")"
  done < <(find "$work/tree" -type l -print0)

  chown -R root:root "$work/tree"
  chmod -R u+rwX,go+rX,go-w "$work/tree"
  mv "$work/tree" "$target"
  chmod 755 "$target"
  record_system_change mkdir "$target" "étape qt (Qt $QT_VERSION officiel)"
  ok "Qt $QT_VERSION installé dans $target"

  manifest "$target" > "$manifest_file"
  chmod 644 "$manifest_file"
  record_system_change file "$manifest_file" ""
  cp "$manifest_file" "$OMM_STATE/qt-$QT_VERSION.manifest"
  local u
  u=$(invoking_user)
  [[ -z $u ]] || chown "$u:" "$OMM_STATE/qt-$QT_VERSION.manifest"
  ok "Manifeste : $manifest_file ($(grep -c '^f ' "$manifest_file") fichiers)"

  rm -rf --one-file-system "$work"
  trap - EXIT
  ok "Zone de travail supprimée"
}

# Étape 3a — dépendances de compilation de quickshell (root).
# Liste fermée, validée le 2026-09-26. apt est d'abord simulé :
# si la transaction réelle toucherait un seul autre paquet (installation,
# mise à jour ou suppression), l'étape s'arrête sans rien installer.
QS_BUILD_DEPS=(libjemalloc-dev libjemalloc2 libpolkit-agent-1-dev libpolkit-gobject-1-dev libcli11-dev libunwind-dev)
# Seules dépendances (Depends) que la transaction peut AJOUTER sur une machine neuve, où elles
# n'étaient pas déjà présentes (relevé du 2026-10-08, Mint 22.3 neuf) :
#   liblzma-dev          Depends de libunwind-dev ;
#   gir1.2-glib-2.0-dev  fournit gir1.2-gio-2.0-dev, Depends de libpolkit-{agent,gobject}-1-dev.
# Tout autre paquet (ou mise à jour/suppression) arrête toujours l'étape.
QS_BUILD_DEPS_PULLED=(liblzma-dev gir1.2-glib-2.0-dev)

pkg_installed() {
  [[ $(dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null) == "ii " ]]
}

step_quickshell_deps() {
  require_root
  local p missing=()
  for p in "${QS_BUILD_DEPS[@]}"; do
    if pkg_installed "$p"; then skip "$p"; else missing+=("$p"); fi
  done
  (( ${#missing[@]} )) || { ok "Toutes les dépendances sont présentes"; return 0; }

  info "Simulation : apt-get install --no-install-recommends ${missing[*]}"
  local sim
  sim=$(LC_ALL=C apt-get -s install --no-install-recommends "${missing[@]}" 2>&1) ||
    die "La simulation apt a échoué :\n$sim"
  local unexpected
  unexpected=$(printf '%s\n' "$sim" | awk '/^(Inst|Remv|Purg) /{print $1, $2}' |
    while read -r action pkg; do
      if [[ $action != Inst ]] || ! printf '%s\n' "${QS_BUILD_DEPS[@]}" "${QS_BUILD_DEPS_PULLED[@]}" | grep -qx "$pkg"; then
        echo "$action $pkg"
      fi
    done)
  [[ -z $unexpected ]] || die "apt toucherait des paquets hors de la liste validée : $unexpected — rien n'a été installé."
  printf '%s\n' "$sim" | grep -E '^Inst ' | sed 's/^/       /'
  ok "Simulation conforme : uniquement des paquets de la liste validée"

  local pulled=()
  for p in "${QS_BUILD_DEPS_PULLED[@]}"; do
    printf '%s\n' "$sim" | grep -q "^Inst $p " && pulled+=("$p")
  done

  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"

  for p in "${missing[@]}"; do
    pkg_installed "$p" || die "$p n'est pas installé après apt-get"
    record_system_change apt "$p" "étape quickshell-deps ($(dpkg-query -W -f '${Version}' "$p"))"
    ok "Installé : $p $(dpkg-query -W -f '${Version}' "$p")"
  done
  for p in "${pulled[@]}"; do
    pkg_installed "$p" || die "$p (dépendance) n'est pas installé après apt-get"
    record_system_change apt "$p" "étape quickshell-deps, dépendance ($(dpkg-query -W -f '${Version}' "$p"))"
    ok "Installé (dépendance) : $p $(dpkg-query -W -f '${Version}' "$p")"
  done
}

# Étape 3e — installation de quickshell (root) : COPIE SEULEMENT.
# L'arbre a été préparé et vérifié en utilisateur par scripts/quickshell-stage.sh
# (install.sh --step quickshell-stage). Cette étape n'exécute ni cmake, ni strip,
# ni aucun script du dossier de compilation : elle
#  1. vérifie le manifeste attendu (QUICKSHELL_STAGE_MANIFEST_SHA256) et le binaire
#     final (QUICKSHELL_STAGED_SHA256) du staging ;
#  2. copie l'arbre dans une zone de travail root, fixe root:root et les droits ;
#  3. exige que l'arbre copié corresponde exactement au manifeste attendu
#     (type, droits, propriétaire, taille, sha256, cible des liens) et revérifie
#     RUNPATH et empreinte ;
#  4. journalise, PUIS déplace dans /opt/omarchy/quickshell/<version> et écrit le manifeste.
step_quickshell_install() {
  require_root
  local version="${QUICKSHELL_TAG#v}"
  local target="$OMM_PREFIX/quickshell/$version"
  local manifest_file="$OMM_PREFIX/quickshell/$version.manifest"
  local stage="$OMM_ROOT/build/quickshell-stage"
  local want_rpath="$OMM_QT_PREFIX/lib"

  QS_WORK="$OMM_PREFIX/quickshell/.work-$version"
  if [[ -e $QS_WORK ]]; then
    rm -rf --one-file-system "$QS_WORK"
    ok "Reliquat de travail supprimé : $QS_WORK"
  fi

  if [[ -e $target ]]; then
    [[ -f $manifest_file ]] || die "$target existe sans manifeste : intervention manuelle requise"
    if diff -q "$manifest_file" <(manifest_full "$target") >/dev/null; then
      skip "quickshell $version installé et conforme au manifeste"
      return 0
    fi
    die "$target existe mais diffère de son manifeste : rien n'est écrasé (intervention manuelle)"
  fi

  # 1. Staging vérifié par ses empreintes épinglées
  [[ -n $QUICKSHELL_STAGED_SHA256 && -n $QUICKSHELL_STAGE_MANIFEST_SHA256 ]] ||
    die "Empreintes du staging non épinglées : lancer d'abord install.sh --step quickshell-stage"
  local expected="$stage/quickshell-$version.manifest"
  [[ -f $expected && -d $stage/tree ]] || die "Staging absent : lancer d'abord install.sh --step quickshell-stage"
  [[ $(sha256sum < "$expected" | cut -d' ' -f1) == "$QUICKSHELL_STAGE_MANIFEST_SHA256" ]] ||
    die "Le manifeste du staging ne correspond pas à l'empreinte épinglée"
  [[ $(sha256sum < "$stage/tree/bin/quickshell" | cut -d' ' -f1) == "$QUICKSHELL_STAGED_SHA256" ]] ||
    die "Le binaire du staging ne correspond pas à l'empreinte épinglée ($QUICKSHELL_STAGED_SHA256)"
  ok "Staging conforme : manifeste et binaire final aux empreintes épinglées"

  # 2. Copie dans une zone de travail root, propriétaire et droits
  install -d -m 700 "$QS_WORK"
  trap 'rm -rf --one-file-system "${QS_WORK:?}"' EXIT
  local tree="$QS_WORK/tree"
  cp -a --no-dereference "$stage/tree" "$tree"
  chown -R -h root:root "$tree"
  chmod -R u+rwX,go+rX,go-w "$tree"
  chmod 755 "$tree"

  # 3. L'arbre copié doit être exactement l'arbre attendu
  if ! diff -u "$expected" <(manifest_full "$tree") > "$QS_WORK/manifest.diff"; then
    sed 's/^/   /' "$QS_WORK/manifest.diff" | head -20 >&2
    die "L'arbre copié diffère du manifeste attendu : rien n'est installé"
  fi
  local got
  got=$(LC_ALL=C readelf -d "$tree/bin/quickshell" | grep -E '\((RUNPATH|RPATH)\)')
  [[ $(echo "$got" | grep -c .) -eq 1 && $got == *"(RUNPATH)"*"Library runpath: [$want_rpath]" ]] ||
    die "RUNPATH inattendu : $got"
  [[ $(sha256sum < "$tree/bin/quickshell" | cut -d' ' -f1) == "$QUICKSHELL_STAGED_SHA256" ]] ||
    die "Empreinte du binaire copié inattendue"
  ok "Arbre copié identique au manifeste attendu (root:root) ; RUNPATH [$want_rpath] ; empreinte conforme"

  # 4. Journal AVANT le déplacement, puis déplacement et manifeste
  record_system_change mkdir "$target" "étape quickshell (${QUICKSHELL_TAG})"
  record_system_change file "$manifest_file" ""
  mv "$tree" "$target"
  install -m 644 -o root -g root "$expected" "$manifest_file"
  diff -q "$manifest_file" <(manifest_full "$target") >/dev/null ||
    die "Après déplacement, $target diffère de son manifeste"
  ok "quickshell $version installé dans $target ; manifeste : $manifest_file"
  cp "$manifest_file" "$OMM_STATE/quickshell-$version.manifest"
  local u
  u=$(invoking_user)
  [[ -z $u ]] || chown "$u:" "$OMM_STATE/quickshell-$version.manifest"

  rm -rf --one-file-system "$QS_WORK"
  trap - EXIT
  ok "Zone de travail supprimée"
}

# Phase 5a — dépendances REQUIRED (voir patches/uwsm.md, « Préparation 4c »).
#  1. exige l'instantané utilisateur state/snapshots/pre-uwsm (scripts/system-snapshot.sh) ;
#  2. copie les 6 .deb de build/debs/uwsm-step dans une zone de travail root et
#     vérifie paquet, version et SHA-256 (UWSM_STEP_DEBS) ;
#  3. simulation apt : exactement 6 « Inst » attendus, 0 suppression, 0 mise à niveau,
#     aucun paquet recommandé — sinon arrêt SANS AUCUNE modification ;
#  4. pose /etc/systemd/user-preset/10-omarchy-mint.preset (SHA-256 épinglé) et
#     vérifie, sur un arbre temporaire, qu'aucun lien global ne serait créé ;
#  5. apt-get install --no-install-recommends des 6 .deb locaux ;
#  6. vérifie : versions, aucun lien global fumon/foot-server, liens globaux
#     existants inchangés, x-terminal-emulator inchangé ; journalise.
UWSM_PRESET=/etc/systemd/user-preset/10-omarchy-mint.preset
uwsm_step_names() { local e; for e in "${UWSM_STEP_DEBS[@]}"; do echo "${e%%|*}"; done; }

step_uwsm() {
  require_root
  local e p v f sha n_ok=0 n_absent=0
  # Préexistant : déjà installé à la version épinglée SANS être dans notre journal (ex. ncurses-term,
  # dépendance d'openssh-server sur une machine neuve). Il n'est ni réinstallé ni journalisé
  # (uninstall.sh ne le retirera donc jamais). Un paquet de la liste installé PAR NOUS sans les autres
  # reste une installation partielle : arrêt.
  local preexisting=()
  for e in "${UWSM_STEP_DEBS[@]}"; do
    IFS='|' read -r p v f sha <<<"$e"
    if pkg_installed "$p"; then
      [[ $(dpkg-query -W -f '${Version}' "$p") == "$v" ]] || die "$p est installé dans une autre version que $v : arrêt"
      if awk -F'\t' -v p="$p" '$1 == "apt" && $2 == p && $3 ~ /^étape uwsm/ {f=1} END {exit !f}' "$OMM_STATE/system-changes.tsv" 2>/dev/null; then
        n_ok=$((n_ok + 1))
      else
        preexisting+=("$p")
      fi
    else
      n_absent=$((n_absent + 1))
    fi
  done
  if ((n_absent == 0)) && [[ -f $UWSM_PRESET ]]; then
    skip "uwsm et dépendances (6 paquets) + preset"; return 0
  fi
  ((n_ok == 0)) || die "Installation partielle détectée ($n_ok/6 paquets installés par cette étape) : vérifier à la main (uninstall.sh --step uwsm)"
  ((${#preexisting[@]} == 0)) || info "Déjà présents à la version épinglée, hors journal (conservés tels quels) : ${preexisting[*]}"
  is_preexisting() { printf '%s\n' "${preexisting[@]}" | grep -qx -- "$1"; }

  local home_dir snap
  home_dir=$(invoking_home)
  snap="$OMM_STATE/snapshots/pre-uwsm"
  [[ -f $snap/dpkg-status.tsv && -f $snap/units-state.tsv ]] ||
    die "Instantané absent : lancer d'abord (sans sudo) scripts/system-snapshot.sh pre-uwsm"

  # Preset : absent, ou déjà présent et identique (reprise après interruption).
  if [[ -e $UWSM_PRESET ]]; then
    [[ $(sha256sum <"$UWSM_PRESET" | cut -d' ' -f1) == "$UWSM_PRESET_SHA256" ]] ||
      die "$UWSM_PRESET existe avec un contenu inattendu : arrêt"
  fi
  local src="$OMM_ROOT/system/systemd/user-preset/10-omarchy-mint.preset"
  [[ $(sha256sum <"$src" | cut -d' ' -f1) == "$UWSM_PRESET_SHA256" ]] || die "Preset du dépôt modifié : $src"

  local work
  work=$(mktemp -d /var/tmp/omm-uwsm.XXXXXX)
  trap 'rm -rf -- "$work"' EXIT
  local debs=()
  for e in "${UWSM_STEP_DEBS[@]}"; do
    IFS='|' read -r p v f sha <<<"$e"
    [[ -f $OMM_ROOT/build/debs/uwsm-step/$f ]] || die "Fichier absent : build/debs/uwsm-step/$f"
    cp -- "$OMM_ROOT/build/debs/uwsm-step/$f" "$work/$f"
    [[ $(sha256sum <"$work/$f" | cut -d' ' -f1) == "$sha" ]] || die "SHA-256 inattendu : $f"
    [[ $(dpkg-deb -f "$work/$f" Package) == "$p" && $(dpkg-deb -f "$work/$f" Version) == "$v" ]] || die "Métadonnées inattendues : $f"
    is_preexisting "$p" || debs+=("./$f")
  done
  chmod 0755 "$work"; chmod 0644 "$work"/*.deb
  ok "6 paquets vérifiés (paquet, version, SHA-256) dans $work ; ${#debs[@]} à installer"

  info "Simulation : apt-get install --no-install-recommends ${debs[*]}"
  local sim unexpected expected n_new=${#debs[@]}
  sim=$(cd "$work" && LC_ALL=C apt-get -s install --no-install-recommends "${debs[@]}" 2>&1) || die "Simulation apt en échec :
$sim"
  expected=$(for e in "${UWSM_STEP_DEBS[@]}"; do IFS='|' read -r p v f sha <<<"$e"; is_preexisting "$p" || echo "Inst $p ($v"; done | sort)
  unexpected=$(printf '%s\n' "$sim" | grep -E '^(Inst|Remv|Purg|Conf) ' | grep -v '^Conf ' | sed -E 's/^(Inst [^ ]+ \([^ ]+).*/\1/' | sort |
    diff - <(printf '%s\n' "$expected") || true)
  [[ -z $unexpected ]] || die "La simulation ne correspond pas aux paquets validés — rien n'a été modifié :
$unexpected"
  printf '%s\n' "$sim" | grep -qE "^0 upgraded, $n_new newly installed, 0 to remove and [0-9]+ not upgraded\.\$" ||
    die "Bilan de simulation inattendu — rien n'a été modifié :
$(printf '%s\n' "$sim" | grep -E 'upgraded|newly')"
  printf '%s\n' "$sim" | grep -E '^Inst ' | sed 's/^/       /'
  ok "Simulation conforme : $n_new nouveaux, 0 supprimé, 0 mis à niveau, aucun recommandé"

  # Preset, puis vérification de son effet sur un arbre temporaire (unités extraites des .deb).
  if [[ ! -d /etc/systemd/user-preset ]]; then
    install -d -m 0755 -o root -g root /etc/systemd/user-preset
    record_system_change mkdir /etc/systemd/user-preset "étape uwsm (dossier créé)"
  fi
  if [[ ! -e $UWSM_PRESET ]]; then
    install -m 0644 -o root -g root "$src" "$UWSM_PRESET"
    record_system_change file "$UWSM_PRESET" ""
  fi
  [[ $(sha256sum <"$UWSM_PRESET" | cut -d' ' -f1) == "$UWSM_PRESET_SHA256" && $(stat -c '%a %U:%G' "$UWSM_PRESET") == "644 root:root" ]] ||
    die "Preset posé mais non conforme"
  ok "Preset posé : $UWSM_PRESET"
  local t="$work/preset-check"
  mkdir -p "$t/usr/lib/systemd/user" "$t/usr/lib/systemd/user-preset" "$t/etc/systemd/user-preset" "$t/x"
  dpkg-deb -x "$work/uwsm_0.26.4-1ppa1_all.deb" "$t/x"; dpkg-deb -x "$work/foot_1.16.2-2ubuntu0.1_amd64.deb" "$t/x"
  cp "$t/x/usr/lib/systemd/user/"{fumon.service,foot-server.service,foot-server.socket} /usr/lib/systemd/user/graphical-session.target "$t/usr/lib/systemd/user/"
  cp /usr/lib/systemd/user-preset/* "$t/x/usr/lib/systemd/user-preset/80-fumon.preset" "$t/usr/lib/systemd/user-preset/"
  cp "$UWSM_PRESET" "$t/etc/systemd/user-preset/"
  for u in fumon.service foot-server.service foot-server.socket; do
    systemctl --root="$t" --global --preset-mode=enable-only preset "$u" >/dev/null 2>&1
  done
  [[ -z $(find "$t/etc/systemd/user" -type l 2>/dev/null) ]] || die "Le preset n'empêcherait pas les liens globaux — paquets NON installés (preset conservé, voir uninstall.sh --step uwsm)"
  ok "Effet du preset vérifié : aucun lien global ne serait créé"

  # État à préserver, relevé juste avant l'installation (au lieu de valeurs propres à la machine
  # d'origine) : services globaux de la session graphique et terminal par défaut.
  local wants_before xte_before
  wants_before=$(find /etc/systemd/user/graphical-session.target.wants -printf '%P\n' 2>/dev/null | grep . | sort | paste -sd' ' || true)
  xte_before=$(update-alternatives --query x-terminal-emulator 2>/dev/null | sed -n 's/^Value: //p')

  info "Installation des ${#debs[@]} paquets"
  (cd "$work" && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${debs[@]}")

  for e in "${UWSM_STEP_DEBS[@]}"; do
    IFS='|' read -r p v f sha <<<"$e"
    pkg_installed "$p" && [[ $(dpkg-query -W -f '${Version}' "$p") == "$v" ]] || die "$p $v absent après apt-get"
    if is_preexisting "$p"; then ok "Préexistant (non journalisé) : $p $v"; continue; fi
    record_system_change apt "$p" "étape uwsm ($v)"
    ok "Installé : $p $v"
  done

  local links
  links=$(find /etc/systemd/user -name 'fumon.service' -o -name 'foot-server.*' 2>/dev/null)
  [[ -z $links ]] || die "Liens globaux inattendus : $links"
  for u in fumon.service foot-server.service foot-server.socket; do
    [[ $(systemctl --global is-enabled "$u" 2>/dev/null) == disabled ]] || die "$u n'est pas « disabled » globalement"
  done
  [[ $(find /etc/systemd/user/graphical-session.target.wants -printf '%P\n' 2>/dev/null | grep . | sort | paste -sd' ' || true) == "$wants_before" ]] ||
    die "graphical-session.target.wants a changé (avant : « $wants_before »)"
  [[ $(update-alternatives --query x-terminal-emulator 2>/dev/null | sed -n 's/^Value: //p') == "$xte_before" ]] ||
    die "x-terminal-emulator a changé (avant : « $xte_before »)"
  ok "Aucune activation globale ; liens existants et x-terminal-emulator inchangés"
  rm -rf -- "$work"
  trap - EXIT
  ok "Étape uwsm terminée. Ensuite (sans sudo) : scripts/system-snapshot.sh post-uwsm"
}

# Phase 5j — dépendances d'exécution appelées par l'upstream (versions.env,
# RUNTIME_APT_*), voir patches/dependencies.md « udiskie (5j) ». Toujours
# --no-install-recommends : les Recommends de udiskie comprennent notification-daemon
# (concurrent de Quickshell). apt est d'abord simulé ; au moindre écart (paquet hors
# liste ou exclu, version, mise à niveau, suppression), rien n'est installé.
step_runtime_deps() {
  require_root
  local e p v missing=() args=()
  for e in "${RUNTIME_APT_REQUESTED[@]}"; do
    p=${e%%|*}; v=${e#*|}
    if pkg_installed "$p"; then
      [[ $(dpkg-query -W -f '${Version}' "$p") == "$v" ]] || die "$p installé en $(dpkg-query -W -f '${Version}' "$p") au lieu de $v"
      skip "$p $v"
    else missing+=("$p"); args+=("$p=$v"); fi
  done
  if (( ${#missing[@]} )); then
    info "Simulation : apt-get install --no-install-recommends ${args[*]}"
    local sim problems
    sim=$(LC_ALL=C apt-get -s install --no-install-recommends "${args[@]}" 2>&1) || die "La simulation apt a échoué :\n$sim"
    problems=$(runtime_apt_sim_problems <<<"$sim")
    [[ -z $problems ]] || die "Transaction apt non conforme — rien n'a été installé :\n$problems"
    printf '%s\n' "$sim" | grep -E '^Inst ' | sed 's/^/       /'
    ok "Simulation conforme : uniquement les paquets et versions de versions.env"
    local before
    before=$(dpkg-query -W -f '${Package}\t${db:Status-Abbrev}\n' | awk -F'\t' '$2 == "ii " {print $1}' | sort)
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${args[@]}"
    for p in $(comm -13 <(printf '%s\n' "$before") <(dpkg-query -W -f '${Package}\t${db:Status-Abbrev}\n' | awk -F'\t' '$2 == "ii " {print $1}' | sort)); do
      record_system_change apt "$p" "étape runtime-deps ($(dpkg-query -W -f '${Version}' "$p"))"
      ok "Installé : $p $(dpkg-query -W -f '${Version}' "$p")"
    done
  fi
  local line bad=0
  while IFS=$'\t' read -r e line; do
    if [[ $e == OK ]]; then ok "$line"; else warn "$line"; bad=1; fi
  done < <(runtime_apt_report)
  ((bad == 0)) || die "Dépendances d'exécution non conformes après l'étape"
  ok "Aucun service n'est activé par ces paquets (vérifier : scripts/omarchy-preflight.sh)"
}

# Phase 5b — xdg-terminal-exec (voir patches/dependencies.md).
XTE_SRC="$OMM_ROOT/build/xdg-terminal-exec-${XTE_TAG}"
step_xte_fetch() {
  require_not_root
  if [[ -d $XTE_SRC/.git && $(git -C "$XTE_SRC" rev-parse HEAD) == "$XTE_COMMIT" ]]; then
    skip "xdg-terminal-exec ${XTE_TAG} déjà récupéré"
  else
    rm -rf "$XTE_SRC.tmp"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$XTE_TAG" "$XTE_REPO" "$XTE_SRC.tmp"
    [[ $(git -C "$XTE_SRC.tmp" rev-parse HEAD) == "$XTE_COMMIT" ]] || die "Le tag ${XTE_TAG} ne pointe pas sur $XTE_COMMIT"
    [[ ! -e $XTE_SRC ]] || mv "$XTE_SRC" "$XTE_SRC.old-$(timestamp)"
    mv "$XTE_SRC.tmp" "$XTE_SRC"
  fi
  [[ -z $(git -C "$XTE_SRC" status --porcelain) ]] || die "Arbre $XTE_SRC modifié"
  [[ $(sha256sum <"$XTE_SRC/xdg-terminal-exec" | cut -d' ' -f1) == "$XTE_SHA256" ]] || die "SHA-256 du script inattendu"
  ok "xdg-terminal-exec ${XTE_TAG} vérifié (commit $XTE_COMMIT, SHA-256 du script)"
}

step_xte_install() {
  require_root
  [[ -d $OMM_PREFIX/bin ]] || die "$OMM_PREFIX/bin absent (étape layout)"
  if [[ -e $XTE_TARGET ]]; then
    [[ $(sha256sum <"$XTE_TARGET" | cut -d' ' -f1) == "$XTE_SHA256" && $(stat -c '%a %U:%G' "$XTE_TARGET") == "755 root:root" ]] ||
      die "$XTE_TARGET existe mais n'est pas conforme : rien n'est écrasé"
    skip "xdg-terminal-exec installé et conforme"; return 0
  fi
  [[ -e /usr/bin/xdg-terminal-exec || -e /usr/local/bin/xdg-terminal-exec ]] &&
    warn "Un xdg-terminal-exec global existe déjà (non modifié)"
  local work
  work=$(mktemp -d /var/tmp/omm-xte.XXXXXX)
  trap 'rm -rf -- "$work"' EXIT
  cp -- "$XTE_SRC/xdg-terminal-exec" "$work/xdg-terminal-exec"
  [[ $(sha256sum <"$work/xdg-terminal-exec" | cut -d' ' -f1) == "$XTE_SHA256" ]] || die "SHA-256 inattendu (copie root)"
  head -1 "$work/xdg-terminal-exec" | grep -qx '#!/bin/sh' || die "En-tête inattendu"
  record_system_change file "$XTE_TARGET" ""
  install -m 0755 -o root -g root "$work/xdg-terminal-exec" "$XTE_TARGET"
  [[ $(sha256sum <"$XTE_TARGET" | cut -d' ' -f1) == "$XTE_SHA256" ]] || die "SHA-256 inattendu après installation"
  rm -rf -- "$work"; trap - EXIT
  ok "Installé : $XTE_TARGET (${XTE_TAG}, 755 root:root) — aucun fichier hors de $OMM_PREFIX/bin"
}

# Phase 5b — upstream Omarchy. L'arbre est extrait des OBJETS git du commit épinglé
# (git archive : ni .git, ni fichier non suivi), droits normalisés d'après les modes
# git (100755 → 755, 100644 → 644, dossiers 755), chaque fichier contrôlé contre son
# blob (git hash-object), puis décrit par un manifeste root:root.
UP_STAGE="$OMM_ROOT/build/upstream-stage-${OMARCHY_TAG}"
step_upstream_tree() {
  require_not_root
  local src="$OMM_ROOT/build/omarchy-${OMARCHY_TAG}"
  [[ $(git -C "$src" rev-parse HEAD) == "$OMARCHY_COMMIT" ]] || die "Référence upstream absente ou différente"
  [[ -z $(git -C "$src" status --porcelain --ignored) ]] || die "Arbre de référence modifié : $src"
  [[ -z $(git -C "$src" ls-files -z -- '.gitattributes' '**/.gitattributes') ]] || die ".gitattributes présent : export à revoir"
  rm -rf "$UP_STAGE"; mkdir -p "$UP_STAGE/tree"
  git -C "$src" archive --format=tar "$OMARCHY_COMMIT" | tar -x -C "$UP_STAGE/tree"
  local mode sha stage path n=0 bad=0
  while IFS=$'\t' read -r meta path; do
    read -r mode sha stage <<<"$meta"
    case $mode in
      100755) chmod 755 "$UP_STAGE/tree/$path" ;;
      100644) chmod 644 "$UP_STAGE/tree/$path" ;;
      120000) [[ -L $UP_STAGE/tree/$path && $(readlink "$UP_STAGE/tree/$path") == $(git -C "$src" cat-file -p "$sha") ]] || bad=$((bad + 1)); n=$((n + 1)); continue ;;
      *) die "Mode git inattendu $mode : $path" ;;
    esac
    [[ $(git hash-object "$UP_STAGE/tree/$path") == "$sha" ]] || { warn "Contenu différent du blob : $path"; bad=$((bad + 1)); }
    n=$((n + 1))
  done < <(git -C "$src" ls-files -s)
  ((bad == 0)) || die "$bad entrée(s) non conforme(s)"
  find "$UP_STAGE/tree" -type d -exec chmod 755 {} +
  local total
  total=$(find "$UP_STAGE/tree" -mindepth 1 ! -type d | wc -l)
  ((total == n)) || die "L'arbre contient $total entrées (fichiers/liens) au lieu de $n"
  manifest_full "$UP_STAGE/tree" root:root >"$UP_STAGE/upstream-${OMARCHY_TAG}.manifest"
  local msha
  msha=$(sha256sum <"$UP_STAGE/upstream-${OMARCHY_TAG}.manifest" | cut -d' ' -f1)
  if [[ -z $UPSTREAM_TREE_MANIFEST_SHA256 ]]; then
    warn "Premier staging : épingler UPSTREAM_TREE_MANIFEST_SHA256=\"$msha\" dans versions.env"
  else
    [[ $msha == "$UPSTREAM_TREE_MANIFEST_SHA256" ]] || die "Manifeste différent de l'empreinte épinglée"
  fi
  ok "Arbre upstream prêt : $n entrées identiques aux objets git du commit $OMARCHY_COMMIT ; manifeste $msha"
}

step_upstream_install() {
  require_root
  [[ -n $UPSTREAM_TREE_MANIFEST_SHA256 ]] || die "Manifeste upstream non épinglé : lancer d'abord install.sh --step upstream-tree"
  if [[ -e $UP_TARGET ]]; then
    [[ -f $UP_MANIFEST ]] || die "$UP_TARGET existe sans manifeste : intervention manuelle"
    diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "$UP_TARGET diffère de son manifeste : rien n'est écrasé"
    skip "Upstream ${OMARCHY_TAG} installé et conforme au manifeste"; return 0
  fi
  local expected="$UP_STAGE/upstream-${OMARCHY_TAG}.manifest"
  [[ -f $expected && -d $UP_STAGE/tree ]] || die "Staging absent : install.sh --step upstream-tree"
  [[ $(sha256sum <"$expected" | cut -d' ' -f1) == "$UPSTREAM_TREE_MANIFEST_SHA256" ]] || die "Manifeste du staging ≠ empreinte épinglée"
  UP_WORK="$OMM_PREFIX/upstream/.work-${OMARCHY_TAG}"
  [[ ! -e $UP_WORK ]] || rm -rf --one-file-system "$UP_WORK"
  install -d -m 700 "$UP_WORK"
  trap 'rm -rf --one-file-system "${UP_WORK:?}"' EXIT
  cp -a --no-dereference "$UP_STAGE/tree" "$UP_WORK/tree"
  chown -R -h root:root "$UP_WORK/tree"
  if ! diff -u "$expected" <(manifest_full "$UP_WORK/tree") >"$UP_WORK/manifest.diff"; then
    sed 's/^/   /' "$UP_WORK/manifest.diff" | head -20 >&2
    die "L'arbre copié diffère du manifeste attendu : rien n'est installé"
  fi
  ok "Arbre copié identique au manifeste épinglé (root:root)"
  record_system_change mkdir "$UP_TARGET" "étape upstream (${OMARCHY_TAG}, ${OMARCHY_COMMIT})"
  record_system_change file "$UP_MANIFEST" ""
  mv "$UP_WORK/tree" "$UP_TARGET"
  install -m 644 -o root -g root "$expected" "$UP_MANIFEST"
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Contrôle final : $UP_TARGET ≠ manifeste"
  rm -rf --one-file-system "$UP_WORK"; trap - EXIT
  ok "Upstream ${OMARCHY_TAG} installé : $UP_TARGET (+ manifeste $UP_MANIFEST)"
}

# Phase 5c-1 — couche d'adaptation Mint. Le manifeste couvre bin/ (sans
# xdg-terminal-exec, installé par sa propre étape), libexec/ et config/.
OV_STAGE="$OMM_ROOT/build/overlay-stage"

step_overlay_stage() {
  require_not_root
  "$OMM_ROOT/scripts/overlay-check.sh" >/dev/null 2>&1 || die "scripts/overlay-check.sh échoue : rien n'est préparé"
  rm -rf "$OV_STAGE"; mkdir -p "$OV_STAGE/tree/bin" "$OV_STAGE/tree/libexec"
  local d f n
  for d in bin libexec; do
    for f in "$OMM_ROOT/overlay/$d"/* "$OMM_ROOT/overlay/$d"/.[!.]*; do
      [[ -e $f || -L $f ]] || continue
      n=$(basename "$f")
      [[ $n == .keep ]] && continue
      if [[ -L $f ]]; then cp -P -- "$f" "$OV_STAGE/tree/$d/$n"
      elif [[ -x $f ]]; then install -m 0755 -- "$f" "$OV_STAGE/tree/$d/$n"
      else install -m 0644 -- "$f" "$OV_STAGE/tree/$d/$n"; fi
    done
  done
  cp -r -- "$OMM_ROOT/config" "$OV_STAGE/tree/config"
  find "$OV_STAGE/tree/config" -name .keep -delete
  find "$OV_STAGE/tree" -type d -exec chmod 755 {} +
  find "$OV_STAGE/tree/config" -type f -exec chmod 644 {} +
  [[ ! -e $OV_STAGE/tree/bin/xdg-terminal-exec ]] || die "overlay/bin ne doit pas contenir xdg-terminal-exec"
  [[ $(find "$OV_STAGE/tree" -name hyprland.lua) == "$OV_STAGE/tree/config/hypr-omarchy/hyprland.lua" ]] ||
    die "hyprland.lua attendu uniquement dans config/hypr-omarchy"
  # Contenu identique au dépôt, fichier par fichier.
  while IFS= read -r -d '' f; do
    local rel=${f#"$OV_STAGE/tree/"} src
    case $rel in bin/* | libexec/*) src="$OMM_ROOT/overlay/$rel" ;; config/*) src="$OMM_ROOT/$rel" ;; esac
    if [[ -L $f ]]; then [[ $(readlink "$f") == $(readlink "$src") ]] || die "Lien différent : $rel"
    else cmp -s "$f" "$src" || die "Contenu différent : $rel"; fi
  done < <(find "$OV_STAGE/tree" -mindepth 2 ! -type d -print0)
  overlay_manifest "$OV_STAGE/tree" root:root >"$OV_STAGE/omarchy-mint-overlay.manifest"
  local msha
  msha=$(sha256sum <"$OV_STAGE/omarchy-mint-overlay.manifest" | cut -d' ' -f1)
  if [[ -z $OVERLAY_STAGE_MANIFEST_SHA256 ]]; then
    warn "Premier staging : épingler OVERLAY_STAGE_MANIFEST_SHA256=\"$msha\" dans versions.env"
  else
    [[ $msha == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] || die "Manifeste différent de l'empreinte épinglée (dépôt modifié ?)"
  fi
  ok "Couche Mint prête : $(grep -c '^[fl] ' "$OV_STAGE/omarchy-mint-overlay.manifest") fichiers/liens ; manifeste $msha"
}

step_overlay_install() {
  require_root
  [[ -n $OVERLAY_STAGE_MANIFEST_SHA256 ]] || die "Manifeste de la couche Mint non épinglé : install.sh --step overlay-stage"
  [[ -f $UP_MANIFEST ]] && diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null ||
    die "Upstream absent ou différent de son manifeste : arrêt"
  if [[ -f $OV_MANIFEST ]]; then
    diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Couche Mint installée ≠ son manifeste : rien n'est écrasé"
    skip "Couche Mint installée et conforme"; return 0
  fi
  local expected="$OV_STAGE/omarchy-mint-overlay.manifest"
  [[ -f $expected && -d $OV_STAGE/tree ]] || die "Staging absent : install.sh --step overlay-stage"
  [[ $(sha256sum <"$expected" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] || die "Manifeste du staging ≠ empreinte épinglée"
  local d n
  for d in bin libexec; do
    for n in $(ls -A "$OV_STAGE/tree/$d"); do
      [[ ! -e $OMM_PREFIX/$d/$n && ! -L $OMM_PREFIX/$d/$n ]] || die "$OMM_PREFIX/$d/$n existe déjà : rien n'est écrasé"
    done
  done
  [[ ! -e $OMM_PREFIX/config ]] || die "$OMM_PREFIX/config existe déjà : rien n'est écrasé"
  OV_WORK="$OMM_PREFIX/.work-overlay"
  [[ ! -e $OV_WORK ]] || rm -rf --one-file-system "$OV_WORK"
  install -d -m 700 "$OV_WORK"
  trap 'rm -rf --one-file-system "${OV_WORK:?}"' EXIT
  cp -a --no-dereference "$OV_STAGE/tree/." "$OV_WORK/"
  chown -R -h root:root "$OV_WORK"; chmod 755 "$OV_WORK"
  if ! diff -u "$expected" <(overlay_manifest "$OV_WORK") >"$OMM_STATE/overlay-install.diff" 2>&1; then
    sed 's/^/   /' "$OMM_STATE/overlay-install.diff" | head -20 >&2
    die "La copie diffère du manifeste attendu : rien n'est installé"
  fi
  rm -f "$OMM_STATE/overlay-install.diff"
  ok "Copie identique au manifeste épinglé (root:root)"
  for d in bin libexec; do
    for n in $(ls -A "$OV_WORK/$d"); do
      record_system_change file "$OMM_PREFIX/$d/$n" ""
      mv -T -- "$OV_WORK/$d/$n" "$OMM_PREFIX/$d/$n"
    done
  done
  record_system_change mkdir "$OMM_PREFIX/config" "étape overlay (couche Mint)"
  mv -T -- "$OV_WORK/config" "$OMM_PREFIX/config"
  record_system_change file "$OV_MANIFEST" ""
  install -m 644 -o root -g root "$expected" "$OV_MANIFEST"
  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Contrôle final : couche Mint ≠ manifeste"
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Contrôle final : upstream modifié !"
  [[ $(sha256sum <"$XTE_TARGET" | cut -d' ' -f1) == "$XTE_SHA256" ]] || die "Contrôle final : xdg-terminal-exec modifié !"
  rm -rf --one-file-system "$OV_WORK"; trap - EXIT
  ok "Couche Mint installée ; upstream et xdg-terminal-exec intacts"
}

# Phase 5c-2 — configuration utilisateur (décision : option a). Copie à l'identique du
# modèle système /opt/omarchy/config/{hypr-omarchy,omarchy} vers ~/.config, sans
# transformation ; dossiers 755, fichiers 644, propriétaire = utilisateur courant.
# Préconditions bloquantes : modèle conforme au manifeste de la couche Mint,
# upstream intact, ~/.config/hypr-omarchy et ~/.config/omarchy absents.

step_config() {
  require_not_root
  local cfg="$HOME/.config" src="$OMM_PREFIX/config" d
  [[ -f $OV_MANIFEST ]] && diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null ||
    die "Modèle /opt/omarchy/config absent ou différent du manifeste de la couche Mint : arrêt"
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Upstream différent de son manifeste : arrêt"
  [[ ! -e $cfg/hypr/hyprland.lua ]] || die "$cfg/hypr/hyprland.lua existe : arrêt"
  if [[ -e $cfg/hypr-omarchy || -e $cfg/omarchy ]]; then
    if [[ -d $cfg/hypr-omarchy && -d $cfg/omarchy ]] &&
      diff -q <(expected_user_config_manifest) <(user_config_manifest "$cfg") >/dev/null; then
      skip "Configuration utilisateur déjà déployée et conforme"; return 0
    fi
    die "~/.config/hypr-omarchy ou ~/.config/omarchy existe déjà : rien n'est écrasé"
  fi
  local stage
  stage=$(mktemp -d "$OMM_STATE/.config-stage.XXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  for d in hypr-omarchy omarchy; do
    (cd "$src" && find "$d" -type d -print0) | while IFS= read -r -d '' x; do install -d -m 0755 "$stage/$x"; done
    (cd "$src" && find "$d" -type f -print0) | while IFS= read -r -d '' x; do install -m 0644 "$src/$x" "$stage/$x"; done
  done
  [[ -z $(cd "$src" && find hypr-omarchy omarchy ! -type d ! -type f) ]] || die "Entrée ni fichier ni dossier dans le modèle"
  diff -u <(expected_user_config_manifest) <(user_config_manifest "$stage") >&2 ||
    die "La copie préparée diffère du modèle : rien n'est déployé"
  for d in hypr-omarchy omarchy; do
    mv -T -- "$stage/$d" "$cfg/$d"
    record_system_change userdir "$cfg/$d" "étape config (copie du modèle $src/$d)"
  done
  rm -rf -- "$stage"; trap - EXIT
  diff -q <(expected_user_config_manifest) <(user_config_manifest "$cfg") >/dev/null || die "Contrôle final : ~/.config ≠ modèle"
  ok "Déployé : $cfg/hypr-omarchy et $cfg/omarchy ($(expected_user_config_manifest | grep -c '^f ') fichiers), identiques au modèle"
}

# Phase 5g — remplacement du seul lanceur installé par la version corrigée en 5f.
# Préconditions (toutes vérifiées AVANT la première écriture) :
#  - couche installée = manifeste installé = manifeste de départ épinglé ;
#  - lanceur installé = ancienne version épinglée ; staging = nouvelle version épinglée ;
#  - nouveau manifeste (staging) = épingle, et il ne diffère de l'installé QUE par la
#    ligne ./libexec/omarchy-mint-session.
# Écritures : le lanceur (755 root:root, renommage atomique) et le manifeste de suivi.
# Anciennes versions sauvegardées dans state/backups/ (hors /opt/omarchy), journalisées.
step_overlay_session_fix() {
  require_root
  local target="$OMM_PREFIX/libexec/omarchy-mint-session" new="$OV_STAGE/tree/libexec/omarchy-mint-session"
  local expected="$OV_STAGE/omarchy-mint-overlay.manifest" line="./libexec/omarchy-mint-session"
  local cur_sha
  cur_sha=$(sha256sum <"$target" | cut -d' ' -f1)
  if [[ $cur_sha == "$OVERLAY_SESSION_FIX_NEW_SHA256" && $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] &&
    diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null; then
    skip "Lanceur corrigé déjà installé et manifeste à jour"; return 0
  fi
  [[ $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_SESSION_FIX_FROM_MANIFEST_SHA256" ]] ||
    die "Manifeste installé inattendu (départ attendu : $OVERLAY_SESSION_FIX_FROM_MANIFEST_SHA256)"
  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Couche installée ≠ manifeste installé : arrêt"
  [[ $cur_sha == "$OVERLAY_SESSION_FIX_OLD_SHA256" && $(stat -c '%a %U:%G' "$target") == "755 root:root" ]] ||
    die "Lanceur installé inattendu ($cur_sha)"
  [[ -f $expected && $(sha256sum <"$expected" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] ||
    die "Staging absent ou différent de l'épingle : install.sh --step overlay-stage"
  [[ $(sha256sum <"$new" | cut -d' ' -f1) == "$OVERLAY_SESSION_FIX_NEW_SHA256" ]] || die "Lanceur du staging inattendu"
  cmp -s "$new" "$OMM_ROOT/overlay/libexec/omarchy-mint-session" || die "Staging ≠ dépôt"
  local changed
  # diff renvoie 1 quand les fichiers diffèrent (cas attendu) : sous set -e/pipefail,
  # l'affectation interromprait l'étape sans message (constaté au premier essai 5g).
  changed=$({ diff "$OV_MANIFEST" "$expected" || true; } | grep '^[<>]' | awk '{print $NF}' | sort -u)
  [[ $changed == "$line" && $(diff "$OV_MANIFEST" "$expected" | grep -c '^[<>]') == 2 ]] ||
    die "Le nouveau manifeste ne diffère pas uniquement par $line : arrêt"
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Upstream ≠ manifeste : arrêt"
  ok "Préconditions : départ f2cf…, ancien lanceur conforme, seul $line change"

  local bdir="$OMM_STATE/backups" ts u
  ts=$(timestamp); u=$(invoking_user)
  mkdir -p "$bdir"
  cp -p "$target" "$bdir/omarchy-mint-session.avant-5g-$ts"
  cp -p "$OV_MANIFEST" "$bdir/omarchy-mint-overlay.manifest.avant-5g-$ts"
  [[ -z $u ]] || chown "$u:" "$bdir" "$bdir/"*"avant-5g-$ts"
  record_system_change file "$target" "$bdir/omarchy-mint-session.avant-5g-$ts"
  install -m 0755 -o root -g root "$new" "$target.new-5g"
  [[ $(sha256sum <"$target.new-5g" | cut -d' ' -f1) == "$OVERLAY_SESSION_FIX_NEW_SHA256" ]] || { rm -f "$target.new-5g"; die "Copie inattendue"; }
  mv -f -- "$target.new-5g" "$target"
  record_system_change file "$OV_MANIFEST" "$bdir/omarchy-mint-overlay.manifest.avant-5g-$ts"
  install -m 0644 -o root -g root "$expected" "$OV_MANIFEST.new-5g"
  mv -f -- "$OV_MANIFEST.new-5g" "$OV_MANIFEST"

  [[ $(sha256sum <"$target" | cut -d' ' -f1) == "$OVERLAY_SESSION_FIX_NEW_SHA256" && $(stat -c '%a %U:%G' "$target") == "755 root:root" ]] ||
    die "Contrôle final : lanceur installé non conforme"
  cmp -s "$target" "$OMM_ROOT/overlay/libexec/omarchy-mint-session" || die "Contrôle final : lanceur ≠ dépôt"
  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Contrôle final : couche ≠ nouveau manifeste"
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Contrôle final : upstream modifié !"
  ok "Lanceur corrigé installé ($OVERLAY_SESSION_FIX_NEW_SHA256) ; manifeste $OVERLAY_STAGE_MANIFEST_SHA256"
}

# Mise à jour ciblée de la couche Mint (5h). Préconditions, toutes vérifiées AVANT la
# première écriture : manifeste installé = départ épinglé et couche conforme ; staging =
# nouvelle épingle ; les chemins qui changent sont EXACTEMENT OVERLAY_UPDATE_PATHS ;
# upstream intact. Chaque fichier : sauvegarde de l'ancien (state/backups), copie
# root:root, renommage atomique ; puis manifeste. Aucune autre écriture sous /opt/omarchy.
# Chemin du dépôt correspondant à une entrée du manifeste de la couche Mint.
overlay_repo_path() {
  case $1 in
    ./bin/* | ./libexec/*) echo "$OMM_ROOT/overlay/${1#./}" ;;
    ./config/*) echo "$OMM_ROOT/${1#./}" ;;
    *) return 1 ;;
  esac
}

step_overlay_update() {
  require_root
  local expected="$OV_STAGE/omarchy-mint-overlay.manifest" rel changed wanted
  if [[ -f $OV_MANIFEST && $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] &&
    diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null; then
    skip "Couche Mint déjà à jour (manifeste $OVERLAY_STAGE_MANIFEST_SHA256)"; return 0
  fi
  [[ $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_UPDATE_FROM_MANIFEST_SHA256" ]] ||
    die "Manifeste installé inattendu (départ attendu : $OVERLAY_UPDATE_FROM_MANIFEST_SHA256)"
  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Couche installée ≠ manifeste installé : arrêt"
  [[ -f $expected && $(sha256sum <"$expected" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] ||
    die "Staging absent ou différent de l'épingle : install.sh --step overlay-stage"
  # diff renvoie 1 quand les fichiers diffèrent : jamais dans une affectation nue (set -e).
  changed=$({ diff "$OV_MANIFEST" "$expected" || true; } | awk '/^[<>]/{print $NF}' | sort -u | paste -sd' ')
  wanted=$(tr ' ' '\n' <<<"$OVERLAY_UPDATE_PATHS" | sort -u | paste -sd' ')
  [[ -n $changed && $changed == "$wanted" ]] || die "Chemins modifiés « $changed » ≠ liste autorisée « $wanted » : arrêt"
  local line kind mode src
  for rel in $OVERLAY_UPDATE_PATHS; do
    line=$(awk -v p="$rel" '$NF == p' "$expected")
    kind=${line%% *}
    [[ $line =~ ^[df]\ (755|644)\ root:root\  ]] || die "$rel : type, droits ou propriétaire inattendus ($line)"
    if [[ $kind == f ]]; then
      src=$(overlay_repo_path "$rel") || die "$rel : chemin hors couche Mint"
      cmp -s "$OV_STAGE/tree/${rel#./}" "$src" || die "$rel : staging ≠ dépôt"
    fi
  done
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Upstream ≠ manifeste : arrêt"
  ok "Préconditions : départ ${OVERLAY_UPDATE_FROM_MANIFEST_SHA256:0:12}…, seuls changent : $wanted"

  local bdir="$OMM_STATE/backups" ts u target
  ts=$(timestamp); u=$(invoking_user)
  mkdir -p "$bdir"
  for rel in $OVERLAY_UPDATE_PATHS; do
    target="$OMM_PREFIX/${rel#./}"
    line=$(awk -v p="$rel" '$NF == p' "$expected")
    kind=${line%% *}; mode=$(awk '{print $2}' <<<"$line")
    if [[ $kind == d ]]; then
      if [[ ! -d $target ]]; then
        install -d -m "0$mode" -o root -g root "$target"
        record_system_change mkdir "$target" "étape overlay-update"
      fi
      continue
    fi
    if [[ -e $target ]]; then
      cp -p "$target" "$bdir/$(basename "$target").avant-update-$ts"
      record_system_change file "$target" "$bdir/$(basename "$target").avant-update-$ts"
    else
      record_system_change file "$target" ""
    fi
    install -m "0$mode" -o root -g root "$OV_STAGE/tree/${rel#./}" "$target.new-update"
    cmp -s "$target.new-update" "$(overlay_repo_path "$rel")" || { rm -f "$target.new-update"; die "Copie inattendue : $rel"; }
    mv -f -- "$target.new-update" "$target"
  done
  cp -p "$OV_MANIFEST" "$bdir/omarchy-mint-overlay.manifest.avant-update-$ts"
  record_system_change file "$OV_MANIFEST" "$bdir/omarchy-mint-overlay.manifest.avant-update-$ts"
  install -m 0644 -o root -g root "$expected" "$OV_MANIFEST.new-update"
  mv -f -- "$OV_MANIFEST.new-update" "$OV_MANIFEST"
  [[ -z $u ]] || chown "$u:" "$bdir" "$bdir/"*".avant-update-$ts"

  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null || die "Contrôle final : couche ≠ nouveau manifeste"
  for rel in $OVERLAY_UPDATE_PATHS; do
    [[ -d $OMM_PREFIX/${rel#./} ]] && continue
    cmp -s "$OMM_PREFIX/${rel#./}" "$(overlay_repo_path "$rel")" || die "Contrôle final : $rel ≠ dépôt"
  done
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null || die "Contrôle final : upstream modifié !"
  ok "Couche Mint mise à jour : $wanted ; manifeste $OVERLAY_STAGE_MANIFEST_SHA256"
}

# Phase 5k — sélecteur LightDM (voir patches/lightdm-session.md). Installe l'entrée
# versionnée system/wayland-sessions/hyprland-omarchy.desktop et masque « Hyprland » et
# « Hyprland (uwsm-managed) » (paquet hyprland) par détournement dpkg LOCAL : aucun
# fichier de paquet supprimé, aucun paquet retiré, ~/.config/hypr non lu ni modifié ;
# une mise à jour du paquet hyprland écrit sous le nom détourné. Idempotente ; tous les
# contrôles (Name=, propriétaire dpkg, détournements existants) avant la première écriture.
step_session() {
  require_root
  local src="$OMM_ROOT/system/wayland-sessions/hyprland-omarchy.desktop" line visible
  ses_record() { record_system_change "$1" "$2" "${3-}"; }
  ses_check "$src" || die "Contrôles préalables en échec : rien n'a été modifié"
  # AccountsService (source de la dernière session pour LightDM) : lu AVANT toute écriture ;
  # indisponible ou utilisateur cible inconnu (hors sudo/pkexec, ou root) → arrêt sans modification.
  ses_as_probe || die "AccountsService : contrôle préalable en échec : rien n'a été modifié"
  ok "Contrôles préalables : entrée du dépôt, propriétaires dpkg, aucun détournement étranger, AccountsService ($SES_AS_USER, XSession « $SES_AS_VALUE »)"
  local out rc=0
  # Première écriture : si SetXSession échoue, rien d'autre n'a été fait.
  out=$(ses_as_migrate) || die "AccountsService : migration en échec : rien n'a été modifié"
  ok "$out"
  out=$(ses_apply "$src") || rc=$?
  [[ -z $out ]] || while IFS= read -r line; do ok "$line"; done <<<"$out"
  if ((rc != 0)); then
    [[ $SES_AS_VALUE != "$LIGHTDM_DMRC_FROM" ]] ||
      ses_as_restore "$SES_AS_UID" "$SES_AS_USER|$LIGHTDM_DMRC_FROM|$LIGHTDM_DMRC_TO|$SES_AS_PATH" || true
    die "Étape session interrompue (voir le journal state/system-changes.tsv pour ce qui a été fait)"
  fi
  visible=$(ses_visible)
  printf '%s\n' "$visible" | sed 's/^/       session LightDM : /'
  [[ $(grep -c '^Hyprland' <<<"$visible") == 1 && $(grep -c '^Hyprland (Omarchy)$' <<<"$visible") == 1 ]] ||
    die "Le sélecteur propose encore une autre session Hyprland"
  ok "Seule session Hyprland proposée : Hyprland (Omarchy)"
  # Dernière session mémorisée (~/.dmrc) : la session masquée « hyprland-uwsm » devient
  # « hyprland-omarchy » ; toute autre valeur, ou l'absence du fichier : rien.
  out=$(ses_dmrc_migrate "$OMM_STATE/backups") || die "~/.dmrc : $out"
  ok "$out"
}

# Phase 5m — écran de verrouillage (voir patches/locking.md). Le shell Omarchy refuse de
# verrouiller sans /etc/pam.d/omarchy-lock-password (« missing-pam »). Version Mint versionnée
# (system/pam.d/) : pile common-auth, comme l'écran de verrouillage de Cinnamon. Ne crée que ce
# fichier (644 root:root) ; ne modifie aucun autre fichier PAM ; n'écrase jamais un fichier
# existant différent. Journal : pamfile. En simulation (OMM_SIM_ROOT) : racine $OMM_SIM_ROOT/sysroot.
step_pam() {
  require_root
  local src="$OMM_ROOT/system/pam.d/omarchy-lock-password" root=${OMM_SIM_ROOT:+$OMM_SIM_ROOT/sysroot}
  local target="$root/etc/pam.d/omarchy-lock-password" f
  for f in common-auth common-account; do
    [[ -f $root/etc/pam.d/$f ]] || die "$root/etc/pam.d/$f absent : rien n'a été modifié"
  done
  [[ $(grep -vE '^\s*(#|$)' "$src" | paste -sd' ') == "@include common-auth @include common-account" ]] ||
    die "Fichier PAM du dépôt inattendu : rien n'a été modifié"
  if [[ -e $target ]]; then
    cmp -s "$src" "$target" || die "$target existe et diffère du dépôt : non écrasé"
    skip "$target identique au dépôt"
  else
    install -m 0644 "$src" "$target.new-omm"
    mv -f -- "$target.new-omm" "$target"
    record_system_change pamfile /etc/pam.d/omarchy-lock-password ""
    ok "Installé : /etc/pam.d/omarchy-lock-password (common-auth de Mint)"
  fi
  [[ $(stat -c '%a' "$target") == 644 ]] && cmp -s "$src" "$target" || die "Contrôle final : $target non conforme"
  ok "Le shell Omarchy détecte ce fichier ; si le verrouillage répond encore « missing-pam » : omarchy-restart-shell"
}

# Terminal de la session Omarchy (phase 5i) : ~/.config/hyprland-xdg-terminals.list, copie du
# modèle /opt/omarchy/config/xdg-terminal-exec/. Lu par xdg-terminal-exec AVANT
# ~/.config/xdg-terminals.list (Cinnamon, jamais modifié). Refuse d'écraser un fichier différent.
step_config_terminal() {
  require_not_root
  local src="$OMM_PREFIX/config/xdg-terminal-exec/hyprland-xdg-terminals.list"
  local dst="$HOME/.config/hyprland-xdg-terminals.list"
  [[ -f $src ]] || die "Modèle absent : $src (install.sh --step overlay-update)"
  cmp -s "$src" "$OMM_ROOT/config/xdg-terminal-exec/hyprland-xdg-terminals.list" || die "Modèle installé ≠ dépôt"
  if [[ -e $dst || -L $dst ]]; then
    cmp -s "$src" "$dst" && { skip "$dst déjà déployé"; return 0; }
    die "$dst existe avec un autre contenu : rien n'est écrasé"
  fi
  install -m 0644 "$src" "$dst.new-omm"
  mv -T -- "$dst.new-omm" "$dst"
  record_system_change userfile "$dst" "étape config-terminal (copie de $src)"
  cmp -s "$src" "$dst" || die "Contrôle final : $dst ≠ modèle"
  ok "Déployé : $dst (foot) ; ~/.config/xdg-terminals.list inchangé"
}

not_yet() {
  die "L'étape « $1 » n'est pas encore implémentée : elle attend la validation des étapes 0 et 1."
}

step_state() {
  case "$1" in
    baseline) [[ -L $OMM_STATE/baseline-initial ]] ;;
    layout) [[ -d $OMM_PREFIX/libexec ]] ;;
    upstream-stage) [[ -d $OMM_ROOT/build/omarchy-${OMARCHY_TAG}/.git ]] ;;
    qt-fetch) ! grep -qE '\|[0-9a-f]{40}\|"$' "$OMM_ROOT/versions.env" && [[ -d $OMM_ROOT/build/qt-dl/$QT_VERSION ]] ;;
    qt) [[ -x $OMM_PREFIX/qt/$QT_VERSION/bin/qtpaths ]] ;;
    quickshell-deps) local p; for p in "${QS_BUILD_DEPS[@]}"; do pkg_installed "$p" || return 1; done ;;
    quickshell-build) [[ -x $OMM_ROOT/build/quickshell-build/src/quickshell ]] ;;
    quickshell-stage) [[ -f $OMM_ROOT/build/quickshell-stage/quickshell-${QUICKSHELL_TAG#v}.manifest && -n $QUICKSHELL_STAGE_MANIFEST_SHA256 ]] ;;
    quickshell) [[ -x $OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}/bin/quickshell ]] ;;
    xdg-terminal-exec-fetch) [[ -d $XTE_SRC/.git ]] ;;
    xdg-terminal-exec) [[ -x $XTE_TARGET ]] ;;
    upstream-tree) [[ -f $UP_STAGE/upstream-${OMARCHY_TAG}.manifest ]] ;;
    upstream) [[ -f $UP_MANIFEST ]] ;;
    overlay-stage) [[ -f $OV_STAGE/omarchy-mint-overlay.manifest ]] ;;
    overlay) [[ -f $OV_MANIFEST ]] ;;
    overlay-session-fix) [[ $(sha256sum <"$OMM_PREFIX/libexec/omarchy-mint-session" | cut -d' ' -f1) == "$OVERLAY_SESSION_FIX_NEW_SHA256" || -e $OMM_PREFIX/libexec/start-hyprland ]] ;;
    config-terminal) [[ -f $HOME/.config/hyprland-xdg-terminals.list ]] ;;
    overlay-update) [[ -f $OV_MANIFEST && $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] ;;
    uwsm) [[ -f /etc/systemd/user-preset/10-omarchy-mint.preset ]] && pkg_installed uwsm && pkg_installed foot ;;
    runtime-deps) [[ $(runtime_apt_report | grep -c '^ÉCHEC') == 0 ]] ;;
    session) [[ -f $(ses_path "$LIGHTDM_SESSION_FILE") ]] && ses_check "$OMM_ROOT/system/wayland-sessions/hyprland-omarchy.desktop" 2>/dev/null &&
      [[ $(ses_diversion_state "${LIGHTDM_HIDDEN_SESSIONS[0]%%|*}") == ours && $(ses_diversion_state "${LIGHTDM_HIDDEN_SESSIONS[1]%%|*}") == ours ]] ;;
    config) [[ -f $HOME/.config/hypr-omarchy/hyprland.lua ]] ;;
    pam) cmp -s "$OMM_ROOT/system/pam.d/omarchy-lock-password" "${OMM_SIM_ROOT:+$OMM_SIM_ROOT/sysroot}/etc/pam.d/omarchy-lock-password" ;;
    *) return 1 ;;
  esac
}

list_steps() {
  local s name who desc state
  for s in "${STEPS[@]}"; do
    IFS='|' read -r name who desc <<< "$s"
    if step_state "$name"; then state="fait   "; else state="à faire"; fi
    printf '  %-15s [%-4s] %s  %s\n' "$name" "$who" "$state" "$desc"
  done
}

guard_hypr_lua() {
  local home_dir
  home_dir=$(invoking_home)
  [[ ! -e $home_dir/.config/hypr/hyprland.lua ]] ||
    die "$home_dir/.config/hypr/hyprland.lua existe : il ne doit pas exister (session Hyprland classique). Arrêt."
}

main() {
  case "${1:-}" in
    --list|"") list_steps ;;
    --step)
      [[ -n ${2:-} ]] || die "Préciser une étape (--list pour la liste)"
      guard_hypr_lua
      case "$2" in
        baseline) step_baseline ;;
        qt-fetch) require_not_root; "$OMM_ROOT/scripts/qt-fetch.sh" ;;
        layout) step_layout ;;
        upstream-stage) step_upstream_stage ;;
        qt) step_qt ;;
        quickshell-deps) step_quickshell_deps ;;
        quickshell-build) die "Compilation : scripts/quickshell-configure.sh puis ninja (étapes validées séparément)" ;;
        quickshell-stage) require_not_root; "$OMM_ROOT/scripts/quickshell-stage.sh" ;;
        quickshell) step_quickshell_install ;;
        uwsm) step_uwsm ;;
        runtime-deps) step_runtime_deps ;;
        overlay-stage) step_overlay_stage ;;
        overlay) step_overlay_install ;;
        overlay-session-fix) step_overlay_session_fix ;;
        overlay-update) step_overlay_update ;;
        config-terminal) step_config_terminal ;;
        xdg-terminal-exec-fetch) step_xte_fetch ;;
        xdg-terminal-exec) step_xte_install ;;
        upstream-tree) step_upstream_tree ;;
        upstream) step_upstream_install ;;
        config) step_config ;;
        session) step_session ;;
        pam) step_pam ;;
        *) die "Étape inconnue : $2" ;;
      esac
      guard_hypr_lua
      ;;
    *) die "Usage : $0 [--list | --step <étape>]" ;;
  esac
}

main "$@"
