#!/bin/bash
# Garde polkit (overlay/libexec/omarchy-mint-polkit-guard) : scénario de la seconde session
# réelle (2026-09-27) et cas limites. Le VRAI script du garde est exécuté ; polkitd, logind,
# le journal et omarchy-restart-shell sont simulés (tests/session/fakes-polkit) : polkitd est
# un service système et ses agents sont liés à des sessions logind réelles, hors de portée
# d'un test sans root. Aucun appel au vrai systemd, logind, journal ou shell.
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}; TESTS=$(dirname "$(readlink -f "$0")")
G=$REPO/overlay/libexec/omarchy-mint-polkit-guard
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }
FP=$TESTS/fakes-polkit
# Garde-fou : le PATH du test ne doit résoudre que des faux pour tout ce que le garde appelle.
for c in systemctl pgrep journalctl loginctl omarchy-restart-shell logger; do
  [[ $(env -i PATH=$FP:/usr/bin:/bin sh -c "command -v $c") == "$FP/$c" ]] || { echo "ARRÊT : $c non simulé"; exit 1; }
done
PIDBASE=4190001   # PID fictifs, au-delà des PID réels usuels : /proc/<pid> absent

setup() { # $1 nom ; $2 session d'affichage ; $3 session de l'agent tiers (vide = aucun) ; $4 ligne initiale
  S=$W/polkit-$1; rm -rf "$S"; mkdir -p "$S"
  echo "$2" >"$S/display"; [[ -n $3 ]] && echo "$3" >"$S/agent_other"
  echo $PIDBASE >"$S/shell_pid"; echo "$4" >"$S/journal-$PIDBASE"; echo 0 >"$S/restarts"
}
FAIL_LINE="WARN quickshell.service.polkit.listener: failed to register listener: GDBus.Error:org.freedesktop.PolicyKit1.Error.Failed: An authentication agent already exists for the given subject"
OK_LINE="INFO: omarchy polkit agent registered"
start_guard() { # $1 = variables supplémentaires
  sleep 600 & parent=$!
  env -i PATH=$FP:/usr/bin:/bin OMM_FAKE_STATE=$S OMARCHY_MINT_SESSION=1 XDG_SESSION_ID=4 \
    OMARCHY_MINT_POLKIT_GUARD_INTERVAL=0.2 "$@" "$G" "$parent" 2>>"$S/stderr" &
  gp=$!
}
stop_guard() { kill "$parent" 2>/dev/null; wait "$parent" 2>/dev/null; for _ in $(seq 20); do kill -0 "$gp" 2>/dev/null || break; sleep 0.2; done; }
wait_for() { local i; for i in $(seq 40); do eval "$1" && return 0; sleep 0.2; done; return 1; }

echo "== Garde polkit : agent tiers présent au démarrage, puis disparu (cas réel)"
setup conflict c2 c2 "$FAIL_LINE"
start_guard
sleep 1.5
ck "1. agent tiers (session c2) enregistré ; shell Omarchy en échec ; session d'affichage = c2 : aucune relance" "[[ \$(cat $S/restarts) == 0 ]]"
ck "   attente journalisée (session d'affichage ≠ session Omarchy)" "grep -q 'attente' $S/logger.log"
rm -f "$S/agent_other"; echo 4 >"$S/display"   # fermeture de l'autre session
ck "2. autre session fermée : le shell est relancé et l'agent Omarchy s'enregistre pour la session 4" "wait_for '[[ -f $S/registered ]]' && [[ \$(cat $S/registered) == 4 ]]"
sleep 1
ck "3. une seule relance ; agent présent ; plus aucune action ensuite" "[[ \$(cat $S/restarts) == 1 && -f $S/registered ]] && grep -q 'agent polkit' $S/logger.log"
ck "4. le garde n'a rien fait d'autre (aucun appel systemctl hors lecture)" "[[ ! -s $S/systemctl.calls ]]"
stop_guard
ck "5. le garde s'arrête avec le lanceur" "! kill -0 $gp 2>/dev/null"

echo "== Garde polkit : enregistrement réussi au démarrage"
setup ok 4 "" "$OK_LINE"
start_guard; sleep 1.5
ck "6. agent déjà enregistré : aucune relance" "[[ \$(cat $S/restarts) == 0 && ! -s $S/logger.log ]]"
stop_guard

echo "== Garde polkit : un autre agent occupe la session Omarchy elle-même"
setup own 4 4 "$FAIL_LINE"
start_guard
ck "7. relances plafonnées à 3, puis abandon journalisé" "wait_for 'grep -q abandon $S/logger.log 2>/dev/null' && [[ \$(cat $S/restarts) == 3 ]]"
sleep 1
ck "8. aucune relance après l'abandon ; l'agent tiers n'est jamais touché" "[[ \$(cat $S/restarts) == 3 && \$(cat $S/agent_other) == 4 ]]"
stop_guard

echo "== Garde polkit : conditions de fonctionnement"
setup nosession 4 "" "$FAIL_LINE"
sleep 600 & parent=$!
env -i PATH=$FP:/usr/bin:/bin OMM_FAKE_STATE=$S OMARCHY_MINT_SESSION=1 OMARCHY_MINT_POLKIT_GUARD_INTERVAL=0.2 "$G" "$parent" 2>>"$S/stderr"; rc=$?
ck "9. sans XDG_SESSION_ID : sortie immédiate (code 0), aucune relance" "[[ $rc == 0 && \$(cat $S/restarts) == 0 ]]"
env -i PATH=$FP:/usr/bin:/bin OMM_FAKE_STATE=$S XDG_SESSION_ID=4 OMARCHY_MINT_POLKIT_GUARD_INTERVAL=0.2 "$G" "$parent" 2>>"$S/stderr"; rc=$?
ck "10. hors session Omarchy (OMARCHY_MINT_SESSION absent) : sortie immédiate" "[[ $rc == 0 && \$(cat $S/restarts) == 0 ]]"
kill "$parent" 2>/dev/null; wait "$parent" 2>/dev/null

echo; echo "RÉSULTAT garde polkit : $pass PASS, $failc FAIL"
exit $((failc > 0))
