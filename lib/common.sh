# shellcheck shell=bash
# Fonctions partagées par install.sh, uninstall.sh et scripts/*.
# À sourcer, ne pas exécuter.

OMM_ROOT="${OMM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
OMM_STATE="$OMM_ROOT/state"
OMM_PREFIX="/opt/omarchy"

# shellcheck source=../versions.env
source "$OMM_ROOT/versions.env"

# Qt isolé réel : sert au RUNPATH et aux contrôles ldd. Jamais redirigé, même en simulation.
OMM_QT_PREFIX="/opt/omarchy/qt/$QT_VERSION"

# Mode simulation (OMM_SIM_ROOT) : le préfixe d'installation et l'état sont redirigés
# vers un dossier jetable, pour rejouer une étape root sous `unshare -r` (root
# fictif, sans aucun droit réel). Refusé vers /opt, /usr, /etc ou /.
if [[ -n ${OMM_SIM_ROOT:-} ]]; then
  case "$OMM_SIM_ROOT" in
    /|/opt|/opt/*|/usr|/usr/*|/etc|/etc/*) echo "OMM_SIM_ROOT interdit : $OMM_SIM_ROOT" >&2; exit 1 ;;
  esac
  [[ $OMM_SIM_ROOT == /* ]] || { echo "OMM_SIM_ROOT doit être absolu" >&2; exit 1; }
  OMM_PREFIX="$OMM_SIM_ROOT/opt/omarchy"
  OMM_STATE="$OMM_SIM_ROOT/state"
fi

if [[ -t 1 ]]; then
  _c_info=$'\e[1;34m' _c_ok=$'\e[1;32m' _c_warn=$'\e[1;33m' _c_err=$'\e[1;31m' _c_off=$'\e[0m'
else
  _c_info='' _c_ok='' _c_warn='' _c_err='' _c_off=''
fi

info() { printf '%s[..]%s %s\n' "$_c_info" "$_c_off" "$*"; }
ok()   { printf '%s[OK]%s %s\n' "$_c_ok" "$_c_off" "$*"; }
skip() { printf '%s[--]%s %s (déjà fait)\n' "$_c_info" "$_c_off" "$*"; }
warn() { printf '%s[!!]%s %s\n' "$_c_warn" "$_c_off" "$*" >&2; }
die()  { printf '%s[ERREUR]%s %s\n' "$_c_err" "$_c_off" "$*" >&2; exit 1; }

timestamp() { date +%Y%m%d-%H%M%S; }

# Manifeste reproductible d'une arborescence : type, droits, taille, sha256 ou
# cible du lien, chemin relatif. Les dates sont exclues volontairement : seul
# le contenu et les droits comptent pour prouver qu'un fichier n'a pas changé.
manifest() {
  local dir="$1"
  [[ -e $dir ]] || { echo "# absent: $dir"; return 0; }
  (
    cd "$dir" || exit 1
    find . -mindepth 1 -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' p; do
      if [[ -L $p ]]; then
        printf 'l %s %s -> %s\n' "$(stat -c %a "$p")" "$p" "$(readlink "$p")"
      elif [[ -d $p ]]; then
        printf 'd %s %s\n' "$(stat -c %a "$p")" "$p"
      elif [[ -f $p ]]; then
        printf 'f %s %s %s %s\n' "$(stat -c %a "$p")" "$(stat -c %s "$p")" "$(sha256sum < "$p" | cut -d' ' -f1)" "$p"
      else
        printf '? %s %s\n' "$(stat -c %a "$p")" "$p"
      fi
    done
  )
}

# Manifeste complet (format 2) : type, droits, propriétaire:groupe, taille, sha256
# ou cible du lien, chemin relatif. Utilisé pour quickshell. `manifest` (format 1,
# sans propriétaire) reste celui du manifeste Qt et de l'état initial.
# $2 facultatif : propriétaire à inscrire à la place du propriétaire réel (sert
# au staging, qui décrit l'arbre tel qu'il sera une fois installé en root:root).
manifest_full() {
  local dir="$1" owner="${2:-}"
  [[ -e $dir ]] || { echo "# absent: $dir"; return 0; }
  (
    cd "$dir" || exit 1
    find . -mindepth 1 -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' p; do
      local own="${owner:-$(stat -c %U:%G "$p")}"
      if [[ -L $p ]]; then
        printf 'l %s %s %s -> %s\n' "$(stat -c %a "$p")" "$own" "$p" "$(readlink "$p")"
      elif [[ -d $p ]]; then
        printf 'd %s %s %s\n' "$(stat -c %a "$p")" "$own" "$p"
      elif [[ -f $p ]]; then
        printf 'f %s %s %s %s %s\n' "$(stat -c %a "$p")" "$own" "$(stat -c %s "$p")" "$(sha256sum < "$p" | cut -d' ' -f1)" "$p"
      else
        printf '? %s %s %s\n' "$(stat -c %a "$p")" "$own" "$p"
      fi
    done
  )
}

# Journal des fichiers système créés/modifiés par omarchy-mint (lu par uninstall.sh).
# Format : ACTION<TAB>CHEMIN<TAB>DÉTAIL
record_system_change() {
  mkdir -p "$OMM_STATE"
  printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$OMM_STATE/system-changes.tsv"
  # Le journal reste la propriété de l'utilisateur, même écrit en root.
  local u
  u=$(invoking_user)
  # En simulation (root fictif, unshare -r), l'utilisateur appelant n'est pas projeté :
  # le journal appartient déjà à l'utilisateur réel.
  [[ -z $u || -n ${OMM_SIM_ROOT:-} ]] || chown "$u:" "$OMM_STATE/system-changes.tsv"
}

# Utilisateur réel derrière sudo ou pkexec (vide si lancé directement).
invoking_user() {
  if [[ -n ${SUDO_USER:-} ]]; then
    echo "$SUDO_USER"
  elif [[ -n ${PKEXEC_UID:-} ]]; then
    getent passwd "$PKEXEC_UID" | cut -d: -f1
  fi
}

# Dossier personnel de l'utilisateur réel, même sous sudo/pkexec.
invoking_home() {
  local u
  u=$(invoking_user)
  if [[ -n $u ]]; then getent passwd "$u" | cut -d: -f6; else echo "$HOME"; fi
}

require_not_root() {
  (( EUID != 0 )) || die "Cette étape se lance en utilisateur normal, sans sudo."
}

require_root() {
  (( EUID == 0 )) || die "Cette étape modifie le système : relancer avec sudo."
}
