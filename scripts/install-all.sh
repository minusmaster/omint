#!/bin/bash
# omarchy-mint — installation complète de la session « Hyprland (Omarchy) » à partir d'un
# Linux Mint 22.x Cinnamon NEUF (ni Hyprland, ni PPA, ni autre configuration Hyprland).
#
# Usage : scripts/install-all.sh [--yes] [--dry-run] [--from ÉTAPE] [--until ÉTAPE] [--tests]
#   --yes      pas de confirmation avant chaque étape (par défaut : confirmation)
#   --dry-run  affiche le plan (fait / à faire) sans rien exécuter
#   --from     commence à cette étape      --until  s'arrête après cette étape
#   --tests    à la fin : tests/session/run.sh (≈ 4 min, aucun effet sur le système)
#
# À lancer en UTILISATEUR, depuis le compte qui utilisera la session (pas avec sudo) : les étapes
# système passent par sudo, qui transmet SUDO_USER (utilisé par l'étape session).
#
# Déroulé (REPRODUIRE.md) :
#   1. état initial (baseline) ;
#   2. préparation du système, qui n'existait pas dans install.sh car ces éléments étaient déjà
#      présents sur la machine d'origine : PPA cppiber/hyprland, Hyprland à la version validée
#      (sans recommandations : elles ajouteraient un démon de notifications concurrent),
#      paquets de compilation, bibliothèques et commandes, police JetBrainsMono Nerd Font ;
#   3. étapes de install.sh, dans l'ordre, et préparations de quickshell (sources épinglées,
#      compilation sans réseau) et d'uwsm (.deb vérifiés, instantanés) ;
#   4. contrôles finaux.
# Les étapes déjà faites sont passées ; arrêt à la première erreur (relancer pour reprendre).
# Toute empreinte ou version différente de versions.env arrête l'étape : audit, puis nouvelle
# épingle seulement après vérification (REPRODUIRE.md, sections 2 et 3).
# Les paquets ajoutés par les étapes de préparation sont journalisés (state/system-changes.tsv,
# action « apt ») : uninstall.sh --purge-packages peut les retirer. Le PPA et la police sont
# journalisés mais jamais retirés automatiquement.

set -euo pipefail
OMM_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$OMM_ROOT/lib/common.sh"
require_not_root

yes=0 dry=0 tests=0 from="" until=""
while (($#)); do
  case $1 in
    --yes) yes=1 ;;
    --dry-run) dry=1 ;;
    --tests) tests=1 ;;
    --from) from=${2:?--from ÉTAPE}; shift ;;
    --until) until=${2:?--until ÉTAPE}; shift ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Option inconnue : $1" ;;
  esac
  shift
done

INSTALL="$OMM_ROOT/install.sh"
B="$OMM_ROOT/build"

# Plan : nom|type ; user / root = étape de install.sh ; prep = préparation de ce script.
PLAN=(
  "baseline|user"
  "ppa|prep" "hyprland|prep" "apt-base|prep" "font|prep"
  "layout|root" "upstream-stage|user" "qt-fetch|user" "qt|root"
  "quickshell-deps|root" "quickshell-sources|prep" "quickshell-build|prep"
  "quickshell-stage|user" "quickshell|root"
  "xdg-terminal-exec-fetch|user" "xdg-terminal-exec|root" "upstream-tree|user" "upstream|root"
  "uwsm-debs|prep" "uwsm|root" "runtime-deps|root"
  "overlay-stage|user" "overlay|root" "config|user" "config-terminal|user"
  "session|root" "pam|root"
)
names=$(printf '%s\n' "${PLAN[@]}" | cut -d'|' -f1)
for s in "$from" "$until"; do
  [[ -z $s ]] || grep -qx -- "$s" <<<"$names" || die "Étape inconnue : $s"
done

installed() { [[ $(dpkg-query -W -f '${db:Status-Abbrev}' "$1" 2>/dev/null) == "ii " ]]; }
installed_list() { dpkg-query -W -f '${Package}\t${db:Status-Abbrev}\n' | awk -F'\t' '$2 == "ii " {print $1}' | sort; }
ppa_present() { grep -rqs 'cppiber/hyprland' /etc/apt/sources.list /etc/apt/sources.list.d/; }
fresh_all() { printf '%s\n' "${FRESH_APT_BUILD[@]}" "${FRESH_APT_RUNTIME_LIBS[@]}" "${FRESH_APT_TOOLS[@]}"; }
missing_of() { local p; for p in "$@"; do installed "${p%%=*}" || echo "$p"; done; }

confirm() {
  ((yes)) && return 0
  local r
  read -r -p "  → $1 ? [o/N/q] " r </dev/tty
  case $r in o|O|oui) return 0 ;; q|Q) info "Arrêt demandé."; exit 0 ;; *) return 1 ;; esac
}

# Installation apt contrôlée : simulation affichée ; refus en cas de suppression, de mise à
# niveau d'un paquet hors liste ou d'un paquet exclu ; journal des paquets réellement ajoutés.
apt_controlled() { # $1 libellé ; $2… paquets (paquet ou paquet=version)
  local label=$1; shift
  local sim bad x before p
  sim=$(LC_ALL=C apt-get -s install --no-install-recommends "$@" 2>&1) || die "Simulation apt en échec :\n$sim"
  printf '%s\n' "$sim" | grep -E '^(Inst|Remv|Purg) ' | sed 's/^/       /'
  bad=$(printf '%s\n' "$sim" | awk '/^(Remv|Purg) /{print $1, $2}')
  for x in "${FRESH_APT_EXCLUDED[@]}" "${RUNTIME_APT_EXCLUDED[@]}"; do
    printf '%s\n' "$sim" | grep -q "^Inst $x " && bad+=$'\n'"Inst $x (exclu)"
  done
  [[ -z ${bad//$'\n'/} ]] || die "Transaction refusée ($label), rien n'a été installé :$bad"
  # Mises à niveau de paquets DÉJÀ installés (« Inst p [ancienne] (nouvelle ») : le PPA Hyprland
  # remplace par exemple PipeWire, libinput et libxkbcommon d'Ubuntu, partagés avec Cinnamon.
  # Elles sont annoncées avant confirmation, puis journalisées (apt-upgrade) : uninstall.sh les
  # signale, sans rétrograder automatiquement.
  local upgrades
  upgrades=$(printf '%s\n' "$sim" | sed -nE 's/^Inst ([^ ]+) \[([^]]+)\] \(([^ ]+) .*/\1\t\2\t\3/p')
  if [[ -n $upgrades ]]; then
    warn "Paquets déjà installés qui seraient MIS À NIVEAU ($label) — partagés avec le reste du système :"
    printf '%s\n' "$upgrades" | awk -F'\t' '{printf "       %s : %s → %s\n", $1, $2, $3}'
  fi
  confirm "Installer ces paquets ($label)" || die "Non confirmé : arrêt"
  before=$(installed_list)
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
  for p in $(comm -13 <(printf '%s\n' "$before") <(installed_list)); do
    record_system_change apt "$p" "install-all $label ($(dpkg-query -W -f '${Version}' "$p"))"
  done
  local old new
  while IFS=$'\t' read -r p old new; do
    [[ -n $p ]] || continue
    [[ $(dpkg-query -W -f '${Version}' "$p" 2>/dev/null) == "$new" ]] || die "$p : mise à niveau vers $new non constatée"
    record_system_change apt-upgrade "$p" "install-all $label ($old → $new)"
  done <<<"$upgrades"
}

clone_pinned() { # $1 dépôt, $2 dossier, $3 commit, $4 tag (vide = clone complet)
  local repo=$1 dir=$2 commit=$3 tag=${4:-}
  if [[ -d $dir/.git ]]; then
    [[ $(git -C "$dir" rev-parse HEAD) == "$commit" ]] || die "$dir : HEAD ≠ commit épinglé $commit"
    skip "$dir"; return 0
  fi
  rm -rf -- "$dir.tmp"
  if [[ -n $tag ]]; then
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$repo" "$dir.tmp"
  else
    git clone -q "$repo" "$dir.tmp"
    git -C "$dir.tmp" -c advice.detachedHead=false checkout -q "$commit"
  fi
  [[ $(git -C "$dir.tmp" rev-parse HEAD) == "$commit" ]] || { rm -rf -- "$dir.tmp"; die "$repo : commit reçu ≠ $commit (tag déplacé ?)"; }
  mv -- "$dir.tmp" "$dir"
  ok "$dir : commit $commit"
}

uwsm_debs_ok() {
  local e p v f sha
  for e in "${UWSM_STEP_DEBS[@]}"; do
    IFS='|' read -r p v f sha <<<"$e"
    [[ -f $B/debs/uwsm-step/$f && $(sha256sum <"$B/debs/uwsm-step/$f" | cut -d' ' -f1) == "$sha" ]] || return 1
  done
}

FONT_DIR="$HOME/.local/share/fonts/JetBrainsMonoNerd"

prep_done() {
  case $1 in
    ppa) ppa_present ;;
    hyprland) [[ $(dpkg-query -W -f '${db:Status-Abbrev}${Version}' hyprland 2>/dev/null) == "ii $HYPRLAND_VERSION" ]] ;;
    apt-base) [[ -z $(missing_of $(fresh_all)) ]] ;;
    font) (( $(fc-list : family 2>/dev/null | grep -ci 'JetBrainsMono Nerd Font') > 0 )) ;;
    quickshell-sources) [[ -d $B/quickshell-${QUICKSHELL_TAG}/.git && -d $B/cpptrace-${CPPTRACE_TAG}/.git && -d $B/libdwarf-lite-${LIBDWARF_COMMIT:0:7}/.git ]] ;;
    quickshell-build) [[ -x $B/quickshell-build/src/quickshell ]] ;;
    uwsm-debs) uwsm_debs_ok && [[ -e $OMM_STATE/snapshots/pre-uwsm ]] ;;
  esac
}

run_prep() {
  case $1 in
    ppa)
      info "Ajout du PPA $HYPRLAND_PPA (source de hyprland et d'uwsm)"
      confirm "Ajouter le PPA $HYPRLAND_PPA" || die "Non confirmé : arrêt"
      sudo add-apt-repository -y "$HYPRLAND_PPA"
      sudo apt-get update -q
      ppa_present || die "PPA absent après add-apt-repository"
      record_system_change ppa "$HYPRLAND_PPA" "install-all (jamais retiré automatiquement)"
      ;;
    hyprland)
      apt-cache madison hyprland 2>/dev/null | grep -q " $HYPRLAND_VERSION " ||
        die "hyprland $HYPRLAND_VERSION n'est plus proposé par le PPA : audit requis (compatibilité avec Omarchy ${OMARCHY_TAG}, Hyprland --verify-config), puis nouvelle épingle"
      info "Hyprland $HYPRLAND_VERSION, sans recommandations (swaync/dunst exclus)"
      apt_controlled hyprland "hyprland=$HYPRLAND_VERSION"
      ;;
    apt-base)
      local m
      mapfile -t m < <(missing_of $(fresh_all))
      info "Paquets manquants (compilation, bibliothèques, commandes) : ${m[*]}"
      apt_controlled base "${m[@]}"
      ;;
    font)
      local arc="$B/fonts/JetBrainsMono-${NERDFONT_VERSION}.tar.xz"
      mkdir -p "$B/fonts"
      if [[ ! -f $arc ]]; then
        curl -fL --proto '=https' -o "$arc.part" "$NERDFONT_URL" || die "Téléchargement de la police impossible"
        mv -- "$arc.part" "$arc"
      fi
      [[ $(sha256sum <"$arc" | cut -d' ' -f1) == "$NERDFONT_SHA256" ]] || die "$arc : SHA-256 ≠ versions.env"
      [[ ! -e $FONT_DIR ]] || die "$FONT_DIR existe déjà sans que la police soit reconnue : vérifier à la main"
      mkdir -p "$FONT_DIR"
      tar -xJf "$arc" -C "$FONT_DIR" --wildcards '*.ttf'
      fc-cache -f "$FONT_DIR" >/dev/null
      record_system_change userdir "$FONT_DIR" "install-all : JetBrainsMono Nerd Font ${NERDFONT_VERSION}"
      ok "Police installée : $(ls "$FONT_DIR" | wc -l) fichiers dans $FONT_DIR"
      ;;
    quickshell-sources)
      clone_pinned "$QUICKSHELL_REPO" "$B/quickshell-${QUICKSHELL_TAG}" "$QUICKSHELL_COMMIT" "$QUICKSHELL_TAG"
      if gpg --list-keys "$QUICKSHELL_GPG_FPR" >/dev/null 2>&1; then
        git -C "$B/quickshell-${QUICKSHELL_TAG}" verify-tag "$QUICKSHELL_TAG" >/dev/null 2>&1 &&
          ok "Tag $QUICKSHELL_TAG signé par $QUICKSHELL_GPG_FPR" || warn "Signature du tag $QUICKSHELL_TAG non vérifiée (commit épinglé vérifié)"
      else
        warn "Clé GPG $QUICKSHELL_GPG_FPR absente : signature du tag non vérifiée (commit épinglé vérifié)"
      fi
      clone_pinned "$CPPTRACE_REPO" "$B/cpptrace-${CPPTRACE_TAG}" "$CPPTRACE_COMMIT" "$CPPTRACE_TAG"
      clone_pinned "$LIBDWARF_REPO" "$B/libdwarf-lite-${LIBDWARF_COMMIT:0:7}" "$LIBDWARF_COMMIT" ""
      ;;
    quickshell-build)
      "$OMM_ROOT/scripts/quickshell-configure.sh"
      "$OMM_ROOT/scripts/quickshell-check-config.sh"
      info "Compilation sans réseau (ninja -j3 sous unshare -rn, ≈ 15 min ; journal : build/quickshell-ninja.log)"
      env -i HOME="$HOME" USER="$USER" LANG=C.UTF-8 TERM="${TERM:-dumb}" PATH=/usr/local/bin:/usr/bin:/bin \
        unshare -rn ninja -C "$B/quickshell-build" -j3 2>&1 | tee "$B/quickshell-ninja.log"
      (( PIPESTATUS[0] == 0 )) || die "Compilation en échec : voir build/quickshell-ninja.log"
      [[ -x $B/quickshell-build/src/quickshell ]] || die "Binaire quickshell absent après ninja"
      local sha
      sha=$(sha256sum <"$B/quickshell-build/src/quickshell" | cut -d' ' -f1)
      [[ $sha == "$QUICKSHELL_BUILD_SHA256" ]] ||
        warn "Binaire compilé $sha ≠ épingle $QUICKSHELL_BUILD_SHA256 : quickshell-stage refusera. Audit requis (REPRODUIRE.md, section 3)."
      ;;
    uwsm-debs)
      local e p v f sha
      mkdir -p "$B/debs/uwsm-step"
      for e in "${UWSM_STEP_DEBS[@]}"; do
        IFS='|' read -r p v f sha <<<"$e"
        [[ -f $B/debs/uwsm-step/$f ]] || (cd "$B/debs/uwsm-step" && apt-get download -q "$p=$v") ||
          die "apt-get download $p=$v impossible (version remplacée par une mise à jour Ubuntu ?) : audit, puis nouvelle épingle"
        [[ $(sha256sum <"$B/debs/uwsm-step/$f" | cut -d' ' -f1) == "$sha" ]] || die "$f : SHA-256 ≠ versions.env"
        ok "$f vérifié"
      done
      [[ -e $OMM_STATE/snapshots/pre-uwsm ]] || "$OMM_ROOT/scripts/system-snapshot.sh" pre-uwsm
      ;;
  esac
}

# --- Préalables ----------------------------------------------------------------------------
grep -qs '^ID=linuxmint' /etc/os-release || warn "Ce n'est pas Linux Mint : non testé"
[[ $(. /etc/os-release; echo "${UBUNTU_CODENAME:-}") == noble ]] || warn "Base Ubuntu ≠ noble (Mint 22.x) : non testé"
[[ $(uname -m) == x86_64 ]] || die "Architecture $(uname -m) : seul x86_64 est prévu (Qt officiel linux_x64)"
[[ ! -e $HOME/.config/hypr/hyprland.lua ]] || die "~/.config/hypr/hyprland.lua existe : arrêt (voir REPRODUIRE.md)"
for c in apt-get dpkg-query sha256sum curl tar unshare sudo; do command -v "$c" >/dev/null || die "Commande absente : $c"; done
command -v git >/dev/null || warn "git absent : il sera installé par l'étape apt-base (nécessaire avant quickshell-sources)"
command -v add-apt-repository >/dev/null || warn "add-apt-repository absent (paquet software-properties-common)"

state() { "$INSTALL" --list 2>/dev/null | awk -v s="$1" '$1 == s {print ($3 == "fait") ? "fait" : "à faire"}'; }

started=$([[ -z $from ]] && echo 1 || echo 0)
((dry)) || { info "Étapes système : sudo va demander le mot de passe."; sudo -v; }
for e in "${PLAN[@]}"; do
  name=${e%%|*}; kind=${e#*|}
  [[ $name == "$from" ]] && started=1
  ((started)) || continue
  if [[ $kind == prep ]]; then
    if prep_done "$name"; then st=fait; else st="à faire"; fi
  else
    st=$(state "$name")
  fi
  if [[ $st == fait ]]; then
    skip "$name [$kind]"
  elif ((dry)); then
    info "à faire : $name [$kind]"
  else
    echo
    info "Étape $name [$kind]"
    if [[ $kind == prep ]] || confirm "Lancer « $name »"; then
      case $kind in
        user) "$INSTALL" --step "$name" ;;
        root) sudo "$INSTALL" --step "$name" ;;
        prep) run_prep "$name" ;;
      esac
      if [[ $name == uwsm ]]; then
        "$OMM_ROOT/scripts/system-snapshot.sh" post-uwsm >/dev/null
        info "Comparer : diff -r state/snapshots/pre-uwsm state/snapshots/post-uwsm"
      fi
      ok "Étape $name terminée"
    else
      warn "Étape $name non lancée : arrêt (les suivantes en dépendent)"; exit 1
    fi
  fi
  [[ $name == "$until" ]] && break
done

((dry)) && exit 0
echo
info "Contrôles finaux"
if "$OMM_ROOT/scripts/overlay-check.sh" >/dev/null; then ok "overlay-check : PASS"; else warn "overlay-check : échec"; fi
if ((tests)); then "$OMM_ROOT/tests/session/run.sh" || warn "tests/session/run.sh : au moins un échec"; fi
"$OMM_ROOT/scripts/omarchy-preflight.sh" --quick || true
ok "Terminé. Ensuite : fermer les autres sessions graphiques, choisir « Hyprland (Omarchy) » dans LightDM, puis les vérifications de REPRODUIRE.md (section 6)."
