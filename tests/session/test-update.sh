#!/bin/bash
# Mises à jour : VRAIS overlay/bin/omarchy-update-available et overlay/bin/omarchy-update
# avec un faux mintupdate-cli, un faux Gestionnaire de mises à jour (OMARCHY_MINT_UPDATE_GUI),
# un faux hyprctl (fenêtres) et un faux omarchy-update-status (journal des appels).
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
source "$REPO/versions.env"
UP=$REPO/build/omarchy-${OMARCHY_TAG}
OV=$REPO/overlay/bin
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }

F=$W/update; rm -rf "$F"; mkdir -p "$F/bin" "$F/state"
export XDG_STATE_HOME=$F/state OMM_FAKE=$F
STAMP=$F/state/omarchy-mint/apt-refresh.stamp

# Faux mintupdate-cli : journalise ses arguments ; « list » affiche $F/updates ;
# échoue si $F/refresh-fails existe et que --refresh-cache est demandé.
cat >"$F/bin/mintupdate-cli" <<'EOS'
#!/bin/bash
echo "$*" >>"$OMM_FAKE/cli.log"
[[ " $* " == *" --refresh-cache "* && -e $OMM_FAKE/refresh-fails ]] && exit 1
[[ -f $OMM_FAKE/updates ]] && cat "$OMM_FAKE/updates"
exit 0
EOS
# Faux hyprctl : un client avec le pid lu dans $F/window.pid, s'il existe.
cat >"$F/bin/hyprctl" <<'EOS'
#!/bin/bash
if [[ -f $OMM_FAKE/window.pid ]]; then printf '[{"pid": %s, "class": "mintUpdate.py"}]\n' "$(cat "$OMM_FAKE/window.pid")"; else echo '[]'; fi
EOS
cat >"$F/bin/omarchy-update-status" <<'EOS'
#!/bin/bash
echo "status $(date +%s%N)" >>"$OMM_FAKE/status.log"
EOS
# Faux Gestionnaire : selon $F/gui-mode, ouvre sa fenêtre, change dpkg, ferme la fenêtre
# en restant vivant (comme le vrai, qui se cache) ; ou quitte tout de suite.
cat >"$F/gui" <<'EOS'
#!/bin/bash
echo "gui $*" >>"$OMM_FAKE/gui.log"
case $(cat "$OMM_FAKE/gui-mode") in
  quit) exit 0 ;;
  normal)
    echo $$ >"$OMM_FAKE/window.pid"; sleep 2
    touch -d '+1 minute' "$OMM_FAKE/dpkg-status"; sleep 2
    rm -f "$OMM_FAKE/window.pid"; sleep 20 ;;
esac
EOS
chmod 755 "$F/bin/"* "$F/gui"
touch "$F/dpkg-status"
export PATH="$F/bin:$PATH"

echo "== omarchy-update-available"
UPD=$'package         audit                                         1:3.1.2-2.1ubuntu0.1\npackage         xorg-server                                   2:21.1.12-1ubuntu1.8'
printf '%s\n' "$UPD" >"$F/updates"
out=$("$OV/omarchy-update-available"); rc=$?
ck "mises à jour : code 0 et liste affichée" '[[ $rc == 0 && $out == "$UPD" ]]'
ck "sans horodatage : liste rafraîchie (--refresh-cache)" '[[ $(tail -1 "$F/cli.log") == "--refresh-cache list" ]]'
ck "horodatage créé après rafraîchissement" '[[ -f $STAMP ]]'
"$OV/omarchy-update-available" >/dev/null
ck "horodatage récent : pas de rafraîchissement" '[[ $(tail -1 "$F/cli.log") == "list" ]]'
touch -d '3 hours ago' "$STAMP"
"$OV/omarchy-update-available" >/dev/null
ck "horodatage de plus de 2 h : rafraîchissement" '[[ $(tail -1 "$F/cli.log") == "--refresh-cache list" ]]'
ck "horodatage renouvelé" '(( $(date +%s) - $(stat -c %Y "$STAMP") < 60 ))'
touch -d '3 hours ago' "$STAMP"; touch "$F/refresh-fails"
out=$("$OV/omarchy-update-available"); rc=$?
ck "rafraîchissement en échec : liste actuelle quand même (code 0)" '[[ $rc == 0 && $out == "$UPD" && $(tail -1 "$F/cli.log") == "list" ]]'
ck "rafraîchissement en échec : horodatage inchangé (nouvel essai)" '(( $(date +%s) - $(stat -c %Y "$STAMP") > 3600 ))'
rm -f "$F/refresh-fails" "$F/updates"; printf '\n' >"$F/updates"
out=$("$OV/omarchy-update-available"); rc=$?
ck "aucune mise à jour (ligne vide) : code 1 et « up to date »" '[[ $rc == 1 && $out == "System is up to date" ]]'
# L'original sur Mint (pas de pacman, pas de dépôt git) : toujours « à jour ».
printf '%s\n' "$UPD" >"$F/updates"
OMARCHY_PATH=/opt/omarchy/upstream/v4.0.4 bash "$UP/bin/omarchy-update-available" >/dev/null 2>&1; rc=$?
ck "original d'Omarchy : code 1 malgré des mises à jour (défaut corrigé)" '[[ $rc == 1 ]]'

echo "== omarchy-update"
OMARCHY_MINT_UPDATE_GUI=$F/absent "$OV/omarchy-update" 2>/dev/null; rc=$?
ck "Gestionnaire introuvable : code 1" '[[ $rc == 1 ]]'

export OMARCHY_MINT_UPDATE_GUI=$F/gui OMARCHY_MINT_DPKG_STATUS=$F/dpkg-status OMARCHY_MINT_UPDATE_TICK=1
echo normal >"$F/gui-mode"; : >"$F/status.log"
start=$SECONDS
"$OV/omarchy-update"; rc=$?
ck "terminal fermé aussitôt : code 130 en moins de 2 s" '[[ $rc == 130 ]] && (( SECONDS - start < 2 ))'
for _ in $(seq 30); do sleep 1; pgrep -f "$OV/omarchy-update --watch" >/dev/null || break; done
ck "Gestionnaire ouvert avec « show »" 'grep -qx "gui show" "$F/gui.log"'
ck "veilleur terminé après fermeture de la fenêtre (Gestionnaire encore vivant)" \
  '! pgrep -f "$OV/omarchy-update --watch" >/dev/null && pgrep -f "^/bin/bash $F/gui show" >/dev/null'
ck "icône rafraîchie au changement de dpkg puis à la fermeture (2 appels)" '[[ $(wc -l <"$F/status.log") == 2 ]]'
pkill -f "^/bin/bash $F/gui show"

echo quit >"$F/gui-mode"; : >"$F/status.log"
"$OV/omarchy-update"
for _ in $(seq 10); do sleep 1; pgrep -f "$OV/omarchy-update --watch" >/dev/null || break; done
ck "Gestionnaire quitté : veilleur arrêté, icône rafraîchie une fois" \
  '! pgrep -f "$OV/omarchy-update --watch" >/dev/null && [[ $(wc -l <"$F/status.log") == 1 ]]'

echo "update : $pass PASS, $failc FAIL"
((failc == 0))
