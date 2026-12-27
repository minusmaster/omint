#!/bin/bash
# omarchy-mint — retrait de la couche Omarchy.
#
# Usage :
#   ./uninstall.sh                 simulation : affiche ce qui serait retiré
#   sudo ./uninstall.sh --apply    retire réellement les éléments système
#   ./uninstall.sh --step uwsm [--apply]
#                                  PURGE exactement les paquets journalisés par
#                                  l'étape uwsm, retire le preset et son dossier
#                                  (si créé par l'étape) ; simulation apt préalable
#   ./uninstall.sh --step session [--apply]
#                                  rétablit les entrées LightDM du paquet hyprland
#                                  (détournements d'omarchy-mint seulement) et retire
#                                  « Hyprland (Omarchy) » si identique au dépôt
#   ./uninstall.sh --step quickshell [--apply]
#                                  retire UNIQUEMENT quickshell (dossier + manifeste
#                                  + lignes de journal) ; Qt et le reste sont conservés
#
# Ne touche JAMAIS à :
#   ~/.config/hypr (session Hyprland classique) et ses sauvegardes,
#   Cinnamon, LightDM (hors les entrées de session de l'étape session), le Qt système,
#   les paquets (sauf --purge-packages) et les détournements dpkg qui ne sont pas les nôtres.
#
# Source : state/system-changes.tsv, rejoué à l'envers. Format :
#   mkdir <chemin>             dossier créé  → supprimé (sous /opt/omarchy uniquement)
#   file  <chemin> [sauvegarde] fichier créé → supprimé, ou sauvegarde restaurée
#   userdir <chemin>           configuration utilisateur copiée → signalée, jamais supprimée
#   userfile <chemin>          fichier utilisateur copié → signalé, jamais supprimé
#   ppa <ppa:…>                PPA ajouté par scripts/install-all.sh → signalé, jamais retiré
#   apt-upgrade <paquet>       paquet existant mis à niveau par install-all.sh → signalé, jamais rétrogradé
#   pamfile <chemin>           /etc/pam.d/omarchy-lock-password → supprimé si identique au dépôt
#   sessionfile <chemin>       entrée de session LightDM → supprimée si identique au dépôt
#   dmrc <chemin> <sha|sauv.>  ~/.dmrc migré (Session=) → original restauré seulement si le
#                              fichier n'a pas changé depuis ; sinon conservé
#   accountsservice <uid> <utilisateur|ancienne|nouvelle|objet>
#                              XSession (D-Bus SetXSession) → ancienne valeur remise seulement
#                              si XSession vaut encore la nouvelle ; sinon conflit signalé
#   divert <chemin> <cible>    détournement dpkg local d'omarchy-mint → retiré (--rename),
#                              le fichier du paquet reprend son nom ; jamais un détournement étranger
#   apt   <paquet>             paquet installé par omarchy-mint → listé ; retiré
#                              seulement avec --purge-packages

set -euo pipefail
OMM_ROOT="$(cd "$(dirname "$0")" && pwd)"
source "$OMM_ROOT/lib/common.sh"
source "$OMM_ROOT/lib/lightdm-sessions.sh"
session_src="$OMM_ROOT/system/wayland-sessions/hyprland-omarchy.desktop"

apply=0 purge_packages=0 step=""
while (( $# )); do
  case "$1" in
    --apply) apply=1 ;;
    --purge-packages) purge_packages=1 ;;
    --step) step="${2:-}"; shift ;;
    *) die "Option inconnue : $1" ;;
  esac
  shift
done
(( apply == 0 )) || require_root

journal="$OMM_STATE/system-changes.tsv"
[[ -s $journal ]] || { ok "Aucune modification système journalisée : rien à retirer."; exit 0; }

# Étape session (5k) : entrées LightDM uniquement ; journal : lignes sessionfile/divert.
if [[ $step == session ]]; then
  lines=$(awk -F'\t' '$1=="sessionfile" || $1=="divert" || $1=="dmrc" || $1=="accountsservice"' "$journal")
  [[ -n $lines ]] || { ok "Aucune entrée de session journalisée : rien à retirer."; exit 0; }
  if (( apply )); then
    while IFS=$'\t' read -r _ path detail; do
      ses_dmrc_restore "$path" "$detail" | sed 's/^/   /' || warn "~/.dmrc : restauration impossible (voir ci-dessus)"
    done < <(awk -F'\t' '$1=="dmrc"' "$journal" | tac)
    while IFS=$'\t' read -r _ path detail; do
      ses_as_restore "$path" "$detail" | sed 's/^/   /' || warn "AccountsService : restauration impossible (voir ci-dessus)"
    done < <(awk -F'\t' '$1=="accountsservice"' "$journal" | tac)
    ses_remove "$session_src" | sed 's/^/   /' || warn "Retrait partiel (voir ci-dessus)"
    cp -a "$journal" "$journal.avant-retrait-session-$(timestamp)"
    awk -F'\t' '!($1=="sessionfile" || $1=="divert" || $1=="dmrc" || $1=="accountsservice")' "$journal" > "$journal.tmp"
    mv "$journal.tmp" "$journal"
    u=$(invoking_user)
    [[ -z $u || -n ${OMM_SIM_ROOT:-} ]] || chown "$u:" "$journal" "$journal".avant-retrait-*
    ok "Entrées de session retirées ; LightDM : $(ses_visible | paste -sd',' | sed 's/,/, /g')"
  else
    printf '%s\n' "$lines" | sed 's/^/   (simulation) retrait : /'
    ok "Simulation terminée. Pour appliquer : sudo $0 --step session --apply"
  fi
  exit 0
fi

# Désinstallation ciblée : retire UNIQUEMENT les éléments d'une étape et leurs
# lignes de journal. Tout le reste (Qt, upstream, bin, autres composants) est conservé.
if [[ $step == uwsm ]]; then
  preset=/etc/systemd/user-preset/10-omarchy-mint.preset
  mapfile -t pkgs < <(awk -F'\t' '$1=="apt" && $3 ~ /^étape uwsm /{print $2}' "$journal")
  preset_dir_created=$(awk -F'\t' '$1=="mkdir" && $2=="/etc/systemd/user-preset"' "$journal")
  (( ${#pkgs[@]} )) || warn "Aucun paquet journalisé par l'étape uwsm"
  if (( ${#pkgs[@]} )); then
    info "Paquets de l'étape uwsm (purge) : ${pkgs[*]}"
    sim=$(LC_ALL=C apt-get -s purge "${pkgs[@]}" 2>&1) || die "Simulation apt en échec :
$sim"
    purged=$(printf '%s\n' "$sim" | awk '/^Purg /{print $2}' | sort)
    others=$(printf '%s\n' "$sim" | grep -E '^(Inst|Remv|Conf) ' || true)
    [[ $purged == "$(printf '%s\n' "${pkgs[@]}" | sort)" && -z $others ]] ||
      die "La purge toucherait d'autres paquets — arrêt :
$sim"
    printf '%s\n' "$sim" | grep -E '^Purg ' | sed 's/^/   /'
    ok "Simulation conforme : purge de ${#pkgs[@]} paquet(s), rien d'autre"
    if (( apply )); then DEBIAN_FRONTEND=noninteractive apt-get purge -y "${pkgs[@]}"; fi
  fi
  if [[ -e $preset ]]; then
    info "Suppression de $preset"
    if (( apply )); then rm -f -- "$preset"; else echo "   (simulation) rm -f -- $preset"; fi
  fi
  if [[ -n $preset_dir_created && -d /etc/systemd/user-preset ]]; then
    info "Suppression du dossier /etc/systemd/user-preset s'il est vide (créé par l'étape)"
    if (( apply )); then rmdir -- /etc/systemd/user-preset || warn "dossier non vide : conservé"
    else echo "   (simulation) rmdir -- /etc/systemd/user-preset (contenu hors preset : $(ls -A /etc/systemd/user-preset | grep -vx 10-omarchy-mint.preset | wc -l))"; fi
  fi
  if (( apply )); then
    cp -a "$journal" "$journal.avant-retrait-uwsm-$(timestamp)"
    awk -F'\t' '!(($1=="apt" && $3 ~ /^étape uwsm /) || $2=="'"$preset"'" || ($1=="mkdir" && $2=="/etc/systemd/user-preset"))' "$journal" >"$journal.tmp"
    mv "$journal.tmp" "$journal"
    u=$(invoking_user)
    [[ -z $u ]] || chown "$u:" "$journal" "$journal".avant-retrait-*
    ok "Étape uwsm retirée. Vérifier : scripts/system-snapshot.sh post-rollback-uwsm puis diff -r avec state/snapshots/pre-uwsm"
  else
    ok "Simulation terminée. Pour appliquer : sudo $0 --step uwsm --apply"
  fi
  exit 0
fi

if [[ -n $step ]]; then
  case "$step" in
    quickshell)
      v="${QUICKSHELL_TAG#v}"
      targets=("$OMM_PREFIX/quickshell/$v.manifest" "$OMM_PREFIX/quickshell/$v")
      ;;
    *) die "Désinstallation ciblée non prévue pour l'étape « $step » (possible : uwsm, quickshell)" ;;
  esac
  for t in "${targets[@]}"; do
    [[ $t == "$OMM_PREFIX/quickshell/"* ]] || die "Cible hors de $OMM_PREFIX/quickshell : $t"
    if [[ -d $t && ! -L $t ]]; then
      info "Suppression du dossier $t"
      if (( apply )); then rm -rf --one-file-system -- "$t"; else echo "   (simulation) rm -rf --one-file-system -- $t"; fi
    elif [[ -e $t || -L $t ]]; then
      info "Suppression de $t"
      if (( apply )); then rm -f -- "$t"; else echo "   (simulation) rm -f -- $t"; fi
    else
      skip "$t absent"
    fi
  done
  # Lignes de journal concernées : chemin exactement égal à l'une des cibles.
  lines=$(awk -F'\t' -v a="${targets[0]}" -v b="${targets[1]}" '$2==a || $2==b' "$journal")
  info "Lignes de journal retirées : $(printf '%s\n' "$lines" | grep -c . || true)"
  printf '%s\n' "$lines" | grep . | sed 's/^/   /' || true
  if (( apply )); then
    cp -a "$journal" "$journal.avant-retrait-$step-$(timestamp)"
    awk -F'\t' -v a="${targets[0]}" -v b="${targets[1]}" '!($2==a || $2==b)' "$journal" > "$journal.tmp"
    mv "$journal.tmp" "$journal"
    u=$(invoking_user)
    [[ -z $u ]] || chown "$u:" "$journal" "$journal".avant-retrait-*
    rm -f "$OMM_STATE/quickshell-$v.manifest"
    ok "Étape « $step » retirée ; journal mis à jour (copie de l'ancien : $journal.avant-retrait-$step-*)"
  else
    ok "Simulation terminée. Pour appliquer : sudo $0 --step $step --apply"
  fi
  exit 0
fi

# Liste blanche : seuls ces emplacements peuvent être supprimés récursivement.
safe_tree() { [[ $1 == "$OMM_PREFIX" || $1 == "$OMM_PREFIX"/* ]]; }

run() {
  if (( apply )); then "$@"; else printf '   (simulation) %s\n' "$*"; fi
}

packages=()
tac "$journal" | while IFS=$'\t' read -r action path detail; do
  case "$action" in
    mkdir)
      if [[ ! -e $path ]]; then skip "$path absent"; continue; fi
      if safe_tree "$path"; then
        info "Suppression du dossier $path"
        run rm -rf --one-file-system -- "$path"
      else
        warn "$path hors de $OMM_PREFIX : suppression seulement s'il est vide"
        run rmdir -- "$path" || true
      fi
      ;;
    file)
      if [[ -n $detail && -e $detail ]]; then
        info "Restauration de $path depuis $detail"
        run cp -a -- "$detail" "$path"
      elif [[ -e $path ]]; then
        info "Suppression de $path"
        run rm -f -- "$path"
      else
        skip "$path absent"
      fi
      ;;
    apt)
      echo "$path" >> "$OMM_STATE/.uninstall-packages"
      ;;
    userfile)
      # Fichier de configuration utilisateur copié : jamais supprimé automatiquement.
      if [[ -e $path ]]; then warn "Fichier utilisateur conservé : $path (à retirer à la main si souhaité)"; else skip "$path absent"; fi
      ;;
    apt-upgrade)
      # Paquet existant mis à niveau (PPA) par scripts/install-all.sh : jamais rétrogradé
      # automatiquement (partagé avec le reste du système, dépendances du PPA).
      warn "Mise à niveau conservée : $path — $detail (retour manuel : sudo apt-get install $path=<ancienne version>)"
      ;;
    ppa)
      # Dépôt de paquets ajouté par scripts/install-all.sh : jamais retiré automatiquement
      # (d'autres paquets peuvent en dépendre).
      warn "PPA conservé : $path (retrait manuel : sudo add-apt-repository --remove $path)"
      ;;
    pamfile)
      # /etc/pam.d/omarchy-lock-password : supprimé seulement s'il est identique au dépôt.
      t="${OMM_SIM_ROOT:+$OMM_SIM_ROOT/sysroot}$path"
      if [[ ! -e $t ]]; then skip "$path absent"
      elif cmp -s "$OMM_ROOT/system/pam.d/omarchy-lock-password" "$t"; then info "Suppression de $path (le verrouillage du shell Omarchy sera refusé)"; run rm -f -- "$t"
      else warn "$path modifié depuis l'installation : conservé"; fi
      ;;
    sessionfile)
      t=$(ses_path "$path")
      if [[ ! -e $t ]]; then skip "$path absent"
      elif cmp -s "$session_src" "$t"; then info "Suppression de l'entrée de session $path"; run rm -f -- "$t"
      else warn "$path modifié depuis l'installation : conservé"; fi
      ;;
    accountsservice)
      # XSession remise à l'ancienne valeur seulement si elle vaut encore la nouvelle (D-Bus).
      if (( apply )); then ses_as_restore "$path" "$detail" || warn "AccountsService : restauration impossible"
      else echo "   (simulation) XSession de ${detail%%|*} : restauration conditionnelle (SetXSession)"; fi
      ;;
    dmrc)
      # Restauré seulement s'il est exactement celui laissé par l'installation.
      if (( apply )); then ses_dmrc_restore "$path" "$detail" || warn "$path : restauration impossible"; else echo "   (simulation) restauration conditionnelle de $path depuis ${detail#*|}"; fi
      ;;
    divert)
      st=$(ses_diversion_state "$path")
      case $st in
        ours) info "Retrait du détournement de $path (le fichier du paquet reprend son nom)"; run ses_undivert "$path" ;;
        none) skip "$path non détourné" ;;
        *) warn "Détournement étranger conservé : $path ($st)" ;;
      esac
      ;;
    userdir)
      # Configuration utilisateur : jamais supprimée automatiquement.
      if [[ -e $path ]]; then warn "Configuration utilisateur conservée : $path (à retirer à la main si souhaité)"; else skip "$path absent"; fi
      ;;
    *) warn "Action inconnue dans le journal : $action $path" ;;
  esac
done

if [[ -s $OMM_STATE/.uninstall-packages ]]; then
  mapfile -t packages < <(sort -u "$OMM_STATE/.uninstall-packages")
  rm -f "$OMM_STATE/.uninstall-packages"
  if (( purge_packages )); then
    info "Retrait des paquets installés par omarchy-mint : ${packages[*]}"
    run apt-get remove -y "${packages[@]}"
  else
    info "Paquets installés par omarchy-mint (conservés, --purge-packages pour les retirer) : ${packages[*]}"
  fi
fi

if (( apply )); then
  mv "$journal" "$journal.retire-$(timestamp)"
  ok "Couche Omarchy retirée. Vérification : scripts/baseline-verify.sh"
else
  ok "Simulation terminée. Pour appliquer : sudo $0 --apply"
fi
