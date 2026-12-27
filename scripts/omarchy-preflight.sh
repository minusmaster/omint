#!/bin/bash
# omarchy-mint — contrôle avant lancement de la session Omarchy (LECTURE SEULE).
#
# Usage : scripts/omarchy-preflight.sh [--quick]
#   --quick  ne recalcule pas les 11 254 empreintes de Qt (propriétaires et
#            présence du manifeste restent vérifiés)
#
# Vérifie l'installation (/opt/omarchy), la configuration utilisateur, l'intégrité
# (manifestes, SHA-256, droits, propriétaires) et l'état systemd de la session.
# N'arrête aucun service, ne masque aucune cible, n'écrit rien (ni systemd, ni
# fichiers) ; aucun sudo. Code de sortie : 0 = prêt, 1 = au moins un ÉCHEC.

set -uo pipefail
source "$(dirname "$0")/../lib/common.sh"
source "$OMM_ROOT/lib/manifests.sh"
source "$OMM_ROOT/lib/runtime-deps.sh"
source "$OMM_ROOT/lib/lightdm-sessions.sh"
require_not_root

quick=0
[[ ${1:-} == --quick ]] && quick=1
fails=0
pass() { printf '  PASS  %s\n' "$*"; }
fail() { printf '  ÉCHEC %s\n' "$*"; fails=$((fails + 1)); }
note() { printf '  INFO  %s\n' "$*"; }
attn() { printf '  ATTENTION %s\n' "$*"; }
sc() { LC_ALL=C systemctl --user "$@"; }

echo "== Installation"
for d in "$OMM_PREFIX/qt/$QT_VERSION" "$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}" "$OMM_PREFIX/bin" \
  "$OMM_PREFIX/libexec" "$UP_TARGET" "$OMM_PREFIX/config"; do
  if [[ -d $d ]]; then pass "$d présent"; else fail "$d absent"; fi
done
for p in "uwsm|0.26.4-1ppa1" "foot|1.16.2-2ubuntu0.1" "util-linux-extra|2.39.3-9ubuntu6.6"; do
  v=$(dpkg-query -W -f '${Version}' "${p%%|*}" 2>/dev/null)
  if [[ $v == "${p#*|}" ]]; then pass "paquet ${p%%|*} $v"; else fail "paquet ${p%%|*} : « ${v:-absent} » au lieu de ${p#*|}"; fi
done
# Dépendances d'exécution (5j) : udiskie (autostart upstream, via uwsm-app) et sa
# dépendance python3-docopt aux versions épinglées ; notification-daemon exclu.
while IFS=$'\t' read -r st msg; do
  if [[ $st == OK ]]; then pass "$msg"; else fail "$msg"; fi
done < <(runtime_apt_report)
for c in uwsm start-hyprland udiskie; do
  command -v "$c" >/dev/null && pass "$c : $(command -v "$c")" || fail "$c introuvable"
done

echo "== Intégrité"
qt_manifest="$OMM_PREFIX/qt/$QT_VERSION.manifest"
if [[ ! -f $qt_manifest ]]; then fail "manifeste Qt absent"
elif ((quick)); then note "Qt : empreintes non recalculées (--quick)"
elif diff -q "$qt_manifest" <(manifest "$OMM_PREFIX/qt/$QT_VERSION") >/dev/null; then pass "Qt $QT_VERSION = manifeste ($(grep -c '^f ' "$qt_manifest") fichiers)"
else fail "Qt $QT_VERSION diffère de son manifeste"; fi
n=$(find "$OMM_PREFIX/qt/$QT_VERSION" \( ! -user root -o ! -group root \) | wc -l)
((n == 0)) && pass "Qt : tout en root:root" || fail "Qt : $n entrée(s) hors root:root"
qs_manifest="$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}.manifest"
if [[ -f $qs_manifest ]] && diff -q "$qs_manifest" <(manifest_full "$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}") >/dev/null; then
  pass "quickshell ${QUICKSHELL_TAG#v} = manifeste (droits et propriétaires compris)"
else fail "quickshell ${QUICKSHELL_TAG#v} absent ou différent de son manifeste"; fi
[[ $(sha256sum <"$OMM_PREFIX/quickshell/${QUICKSHELL_TAG#v}/bin/quickshell" 2>/dev/null | cut -d' ' -f1) == "$QUICKSHELL_STAGED_SHA256" ]] &&
  pass "binaire quickshell : SHA-256 épinglé" || fail "binaire quickshell : SHA-256 inattendu"
if [[ -f $UP_MANIFEST && $(sha256sum <"$UP_MANIFEST" | cut -d' ' -f1) == "$UPSTREAM_TREE_MANIFEST_SHA256" ]] &&
  diff -q "$UP_MANIFEST" <(manifest_full "$UP_TARGET") >/dev/null; then
  pass "upstream ${OMARCHY_TAG} intact (manifeste épinglé ${UPSTREAM_TREE_MANIFEST_SHA256:0:12}…)"
else fail "upstream ${OMARCHY_TAG} absent, modifié, ou manifeste non épinglé"; fi
if [[ -f $OV_MANIFEST && $(sha256sum <"$OV_MANIFEST" | cut -d' ' -f1) == "$OVERLAY_STAGE_MANIFEST_SHA256" ]] &&
  diff -q "$OV_MANIFEST" <(overlay_manifest "$OMM_PREFIX") >/dev/null; then
  pass "couche Mint bin/libexec/config = manifeste épinglé ${OVERLAY_STAGE_MANIFEST_SHA256:0:12}…"
else fail "couche Mint absente, modifiée, ou manifeste non épinglé"; fi
# La copie installée doit correspondre au dépôt (ex. correction 5f du lanceur non
# encore installée) : sinon ce ne serait pas le code testé qui serait lancé.
stale=()
for f in "$OMM_ROOT"/overlay/bin/* "$OMM_ROOT"/overlay/libexec/*; do
  t="$OMM_PREFIX/${f#"$OMM_ROOT"/overlay/}"
  if [[ -L $f ]]; then [[ -L $t && $(readlink "$t") == $(readlink "$f") ]] || stale+=("${t#"$OMM_PREFIX"/}")
  else cmp -s "$f" "$t" || stale+=("${t#"$OMM_PREFIX"/}"); fi
done
while IFS= read -r -d '' f; do
  cmp -s "$f" "$OMM_PREFIX/${f#"$OMM_ROOT"/}" || stale+=("${f#"$OMM_ROOT"/}")
done < <(find "$OMM_ROOT/config" -type f ! -name .keep -print0)
if ((${#stale[@]} == 0)); then pass "couche Mint installée identique au dépôt"
else fail "couche Mint installée différente du dépôt (${stale[*]}) : mettre à jour /opt/omarchy avant le lancement"; fi
[[ $(sha256sum <"$XTE_TARGET" 2>/dev/null | cut -d' ' -f1) == "$XTE_SHA256" && $(stat -c '%a %U:%G' "$XTE_TARGET") == "755 root:root" ]] &&
  pass "xdg-terminal-exec ${XTE_TAG} : SHA-256, 755 root:root" || fail "xdg-terminal-exec absent ou non conforme"

echo "== Configuration utilisateur"
if [[ -d $HOME/.config/hypr-omarchy && -d $HOME/.config/omarchy ]] &&
  diff -q <(expected_user_config_manifest) <(user_config_manifest "$HOME/.config") >/dev/null; then
  pass "~/.config/hypr-omarchy et ~/.config/omarchy = modèle /opt/omarchy/config"
else
  # ~/.config/omarchy s'enrichit en session (thèmes, polices, état) : on ne compare
  # alors que les fichiers issus du modèle.
  bad=0
  for f in $(cd "$OMM_PREFIX/config" && find hypr-omarchy omarchy -type f); do
    cmp -s "$OMM_PREFIX/config/$f" "$HOME/.config/$f" || { bad=$((bad + 1)); note "différent ou absent : ~/.config/$f"; }
  done
  ((bad == 0)) && pass "fichiers du modèle présents et identiques (contenu utilisateur ajouté depuis)" ||
    fail "$bad fichier(s) du modèle différent(s) ou absent(s)"
fi
[[ ! -e $HOME/.config/hypr/hyprland.lua ]] && pass "~/.config/hypr/hyprland.lua absent" || fail "~/.config/hypr/hyprland.lua existe"
if cmp -s "$OMM_PREFIX/config/xdg-terminal-exec/hyprland-xdg-terminals.list" "$HOME/.config/hyprland-xdg-terminals.list" 2>/dev/null; then
  pass "terminal de session : ~/.config/hyprland-xdg-terminals.list = modèle (foot)"
else
  attn "terminal de session : ~/.config/hyprland-xdg-terminals.list absent ou différent du modèle (install.sh --step config-terminal) — xdg-terminal-exec suivra ~/.config/xdg-terminals.list"
fi
# grep -c lit toute la sortie : avec pipefail, grep -q couperait fc-list (SIGPIPE).
if (( $(fc-list : family 2>/dev/null | grep -ci 'JetBrainsMono Nerd Font') > 0 )); then pass "police JetBrainsMono Nerd Font disponible"
else attn "police JetBrainsMono Nerd Font introuvable (monospace d'Omarchy)"; fi

echo "== Sélecteur LightDM (5k)"
visible=$(ses_visible)
note "sessions proposées : $(paste -sd'|' <<<"$visible" | sed 's/|/, /g')"
if [[ $visible == "$(printf '%s\n' "${LIGHTDM_EXPECTED_SESSIONS[@]}" | LC_ALL=C sort)" ]] &&
  cmp -s "$OMM_ROOT/system/wayland-sessions/hyprland-omarchy.desktop" "$LIGHTDM_SESSION_FILE"; then
  pass "seule session Hyprland : Hyprland (Omarchy) (entrée identique au dépôt)"
else
  attn "sélecteur LightDM différent de l'objectif (Cinnamon ×3 + Hyprland (Omarchy)) : install.sh --step session"
fi
for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do
  st=$(ses_diversion_state "${e%%|*}")
  case $st in
    ours) pass "${e%%|*} : détourné par omarchy-mint (fichier du paquet conservé)" ;;
    none) note "${e%%|*} : non détourné" ;;
    *) fail "${e%%|*} : détournement étranger ($st)" ;;
  esac
done
grep -rqsE '^[[:space:]]*sessions-directory' /etc/lightdm/lightdm.conf /etc/lightdm/lightdm.conf.d/ &&
  attn "sessions-directory redéfini dans /etc/lightdm : le modèle du sélecteur peut être faux"
# LightDM lit la dernière session d'AccountsService (XSession) s'il est présent, ~/.dmrc sinon.
xs=$(busctl --system get-property org.freedesktop.Accounts "/org/freedesktop/Accounts/User$(id -u)" \
  org.freedesktop.Accounts.User XSession 2>/dev/null | sed -n 's/^s "\(.*\)"$/\1/p')
[[ -z $xs || -f /usr/share/wayland-sessions/$xs.desktop || -f /usr/share/xsessions/$xs.desktop ]] ||
  attn "AccountsService : dernière session « $xs » plus proposée (source principale de LightDM ; non modifiée par omarchy-mint)"
dmrc=$(sed -n 's/^Session=//p' "$HOME/.dmrc" 2>/dev/null)
[[ -z $dmrc || -f /usr/share/wayland-sessions/$dmrc.desktop || -f /usr/share/xsessions/$dmrc.desktop ]] ||
  note "~/.dmrc : dernière session « $dmrc » plus proposée ; LightDM présélectionnera une autre session"

echo "== Session systemd (lecture seule)"
blocking=$(sc list-units --no-legend --plain --state=active,activating graphical-session-pre.target \
  graphical-session.target 'wayland-session-pre@*.target' 'wayland-session@*.target' 'wayland-wm@*.service' 2>/dev/null |
  awk '{print $1}' | paste -sd' ')
if [[ -z $blocking ]]; then
  pass "aucune session graphique systemd active (graphical-session.target inactif)"
else
  holders=$(sc show -p RequiredBy -p BoundBy -p WantedBy --value graphical-session.target | tr '\n' ' ' | xargs)
  fail "session graphique systemd active : $blocking${holders:+ (retenue par : $holders)} — omarchy-mint-session refusera de démarrer"
fi
if [[ $(sc is-active docker-desktop.service 2>/dev/null) == active ]]; then
  attn "Docker Desktop tourne : l'arrêter avant le lancement (menu Docker Desktop « Quit », ou : systemctl --user stop docker-desktop)"
fi
for u in hypridle.service swaync.service waybar.service; do
  note "$u : $(sc show -p ActiveState --value "$u") (arrêté puis restauré par le lanceur s'il est actif)"
done
for u in fumon.service foot-server.service foot-server.socket; do
  a=$(sc show -p ActiveState --value "$u"); e=$(sc show -p UnitFileState --value "$u"); g=$(LC_ALL=C systemctl --global is-enabled "$u" 2>&1 | head -1)
  if [[ $a != active && $e != enabled && $g != enabled ]]; then pass "$u : $a, utilisateur $e, global $g"
  else fail "$u : $a, utilisateur $e, global $g (doit rester désactivé)"; fi
done
note "xdg-desktop-autostart.target : $(sc show -p LoadState --value xdg-desktop-autostart.target) (masqué temporairement par le lanceur)"
leftovers=0
[[ -e ${XDG_RUNTIME_DIR:-/nonexistent}/omarchy-mint/session-state ]] && { attn "état d'une session précédente non restaurée (le lanceur le nettoiera)"; leftovers=1; }
ls "${XDG_RUNTIME_DIR:-/nonexistent}"/systemd/user/*.service.d/50-omarchy-mint-session.conf >/dev/null 2>&1 && { attn "compléments temporaires présents"; leftovers=1; }
sc show-environment 2>/dev/null | grep -q '^OMARCHY_MINT_SESSION=' && { attn "OMARCHY_MINT_SESSION présent dans l'environnement systemd"; leftovers=1; }
((leftovers)) || pass "aucun reste d'une session Omarchy précédente"

echo "== Contexte"
note "session courante : ${XDG_SESSION_TYPE:-?} ${XDG_CURRENT_DESKTOP:-} — le premier lancement se fait depuis un TTY, après fermeture des sessions graphiques (patches/first-launch.md)"
while read -r id _ user seat tty state _; do
  [[ $user == "$(id -un)" ]] || continue
  t=$(loginctl show-session "$id" -p Type --value 2>/dev/null); dsk=$(loginctl show-session "$id" -p Desktop --value 2>/dev/null)
  note "session logind $id : type=$t bureau=${dsk:--} état=$state"
done < <(loginctl list-sessions --no-legend 2>/dev/null)

echo
if ((fails == 0)); then ok "Préflight : PRÊT"; exit 0; else warn "Préflight : $fails échec(s) — NE PAS lancer la session Omarchy"; exit 1; fi
