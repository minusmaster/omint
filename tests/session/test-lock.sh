#!/bin/bash
# Verrouillage de la session Omarchy (5m).
#  - fichier PAM system/pam.d/omarchy-lock-password : VRAIE libpam (pam_start_confdir) sur un
#    dossier de configuration de TEST (copies de common-auth/common-account de la machine),
#    mot de passe volontairement faux : la pile doit aboutir à PAM_AUTH_ERR (7), comme celle de
#    l'écran de verrouillage de Cinnamon ; rien n'est installé ;
#  - étape root « pam » : VRAIS install.sh/uninstall.sh en root fictif (unshare -r, OMM_SIM_ROOT) ;
#  - garde de veille : VRAI overlay/libexec/omarchy-mint-sleep-lock-guard avec un faux moniteur
#    (fakes-lock/), jamais le vrai (qui prendrait un verrou d'inhibition réel).
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
TESTS=$(dirname "$(readlink -f "$0")")
PAMF=$REPO/system/pam.d/omarchy-lock-password
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }
real_pam=$( (ls -la /etc/pam.d; sha256sum /etc/pam.d/* 2>/dev/null) | sha256sum)

echo "== Verrouillage : PAM"
body=$(grep -vE '^\s*(#|$)' "$PAMF" | paste -sd' ')
ck "1. fichier PAM : @include common-auth + common-account (pile de Mint), rien d'autre" "[[ '$body' == '@include common-auth @include common-account' ]]"
ck "2. aucune référence Arch (system-local-login, pam_systemd_home, pam_faillock hors commentaires)" \
  "! grep -vE '^\s*#' $PAMF | grep -qE 'system-local-login|pam_systemd_home|pam_faillock'"
C=$W/pam-confdir; rm -rf "$C"; mkdir -p "$C"
cp /etc/pam.d/common-auth /etc/pam.d/common-account /etc/pam.d/cinnamon-screensaver "$C/"
cp "$PAMF" "$C/omarchy-lock-password"
ME=$(id -un)
r_omm=$(python3 "$TESTS/pam-check.py" "$C" omarchy-lock-password "$ME" 'omarchy-mint-test-mot-de-passe-faux' 2>/dev/null)
r_cin=$(python3 "$TESTS/pam-check.py" "$C" cinnamon-screensaver "$ME" 'omarchy-mint-test-mot-de-passe-faux' 2>/dev/null)
ck "3. VRAIE libpam, mot de passe faux : PAM_AUTH_ERR (7), la pile se charge et pam_unix répond (obtenu : $r_omm)" "[[ '$r_omm' == 7 ]]"
ck "4. même résultat que l'écran de verrouillage de Cinnamon (cinnamon-screensaver : $r_cin)" "[[ '$r_omm' == '$r_cin' ]]"
up=$W/pam-confdir-arch; rm -rf "$up"; mkdir -p "$up"; cp /etc/pam.d/common-auth /etc/pam.d/common-account "$up/"
sed -n "/^as_root tee \/etc\/pam.d\/omarchy-lock-password/,/^EOF/p" "$REPO/build/omarchy-v4.0.4/bin/omarchy-apply-lock" | sed '1d;$d' >"$up/omarchy-lock-password"
r_arch=$(python3 "$TESTS/pam-check.py" "$up" omarchy-lock-password "$ME" 'omarchy-mint-test-mot-de-passe-faux' 2>/dev/null)
ck "5. référence : version Arch d'upstream sur Mint → résultat obtenu : $r_arch (documenté)" "[[ -n '$r_arch' ]]"

echo "== Verrouillage : étape pam (root fictif)"
S=$W/pam-sim; mksim() { rm -rf "$S"; mkdir -p "$S/sysroot/etc/pam.d" "$S/state"; cp -p /etc/pam.d/common-auth /etc/pam.d/common-account "$S/sysroot/etc/pam.d/"; }
sim() { OMM_SIM_ROOT=$S unshare -r "$@"; }
T=$S/sysroot/etc/pam.d/omarchy-lock-password
mksim; sim "$REPO/install.sh" --step pam >"$W/pam-install1.log" 2>&1; r1=$?
ck "6. install.sh --step pam : fichier identique au dépôt, 644 ; journal « pamfile »" \
  "((r1 == 0)) && cmp -s $PAMF $T && [[ \$(stat -c %a $T) == 644 ]] && grep -qxP 'pamfile\t/etc/pam.d/omarchy-lock-password\t' $S/state/system-changes.tsv"
j1=$(sha256sum <"$S/state/system-changes.tsv"); sim "$REPO/install.sh" --step pam >/dev/null 2>&1; r2=$?
ck "7. idempotence : second passage sans écriture ni journal" "((r2 == 0)) && [[ \$(sha256sum <$S/state/system-changes.tsv) == '$j1' ]]"
ck "8. install.sh --list : étape pam « fait »" "OMM_SIM_ROOT=$S $REPO/install.sh --list 2>/dev/null | grep -E '^  pam ' | grep -q fait"
sim "$REPO/uninstall.sh" --apply >"$W/pam-uninstall1.log" 2>&1
ck "9. uninstall.sh --apply : fichier retiré ; common-auth/common-account intacts" \
  "[[ ! -e $T ]] && cmp -s /etc/pam.d/common-auth $S/sysroot/etc/pam.d/common-auth && cmp -s /etc/pam.d/common-account $S/sysroot/etc/pam.d/common-account"
mksim; sim "$REPO/install.sh" --step pam >/dev/null 2>&1; echo '# modifié à la main' >>"$T"; t0=$(sha256sum <"$T")
sim "$REPO/uninstall.sh" --apply >"$W/pam-uninstall2.log" 2>&1
ck "10. fichier modifié après l'installation : conservé par uninstall (signalé)" "[[ \$(sha256sum <$T) == '$t0' ]] && grep -q 'modifié depuis' $W/pam-uninstall2.log"
mksim; printf 'auth required pam_deny.so\n' >"$T"; t0=$(sha256sum <"$T")
sim "$REPO/install.sh" --step pam >/dev/null 2>&1; r3=$?
ck "11. fichier existant différent : refus, non écrasé, rien journalisé" "((r3 != 0)) && [[ \$(sha256sum <$T) == '$t0' ]] && ! grep -q pamfile $S/state/system-changes.tsv 2>/dev/null"
mksim; rm -f "$S/sysroot/etc/pam.d/common-auth"; sim "$REPO/install.sh" --step pam >/dev/null 2>&1; r4=$?
ck "12. common-auth absent : refus sans rien créer" "((r4 != 0)) && [[ ! -e $T ]]"

echo "== Verrouillage : garde de veille (moniteur simulé)"
F=$W/sleep-fake; rm -rf "$F"; mkdir -p "$F/log" "$F/omarchy/bin"; cp "$TESTS/fakes-lock/omarchy-system-sleep-monitor" "$F/omarchy/bin/"
G=$REPO/overlay/libexec/omarchy-mint-sleep-lock-guard
sleep 1000 & parent=$!
OMARCHY_MINT_SESSION=1 OMARCHY_PATH=$F/omarchy OMM_FAKE_SLEEP=$F/log OMARCHY_MINT_SLEEP_GUARD_RESTART=0.2 "$G" "$parent" 2>/dev/null & guard=$!
sleep 1.5
first=$(awk '/^start/{print $2; exit}' "$F/log/monitor.log" 2>/dev/null); pg=$(awk '/^start/{print $3; exit}' "$F/log/monitor.log" 2>/dev/null)
ck "13. moniteur démarré dans son propre groupe de processus (PID = groupe)" "[[ -n '$first' && '$first' == '$pg' ]]"
kill -- "-$first" 2>/dev/null   # le moniteur (et son enfant) se termine, comme après une veille
sleep 2.5
ck "14. moniteur terminé (après une veille) : relancé une fois, comme Restart=always" "[[ \$(grep -c '^start' $F/log/monitor.log) == 2 ]]"
last=$(awk '/^start/{p=$2} END{print p}' "$F/log/monitor.log"); child=$(awk '/^child/{p=$2} END{print p}' "$F/log/monitor.log")
kill "$parent"; sleep 2.5
ck "15. fin du lanceur : garde arrêté, moniteur ET son enfant arrêtés (groupe entier)" \
  "! kill -0 $guard 2>/dev/null && ! kill -0 $last 2>/dev/null && ! kill -0 $child 2>/dev/null"
sleep 1000 & parent=$!; : >"$F/log/monitor.log"
env -u OMARCHY_MINT_SESSION OMARCHY_PATH=$F/omarchy OMM_FAKE_SLEEP=$F/log "$G" "$parent" 2>/dev/null; rn=$?
OMARCHY_MINT_SESSION=1 OMARCHY_PATH=$F/absent "$G" "$parent" 2>/dev/null; ra=$?
kill "$parent"
ck "16. hors session Omarchy, ou moniteur absent : sortie immédiate, rien lancé" "((rn == 0 && ra == 0)) && [[ ! -s $F/log/monitor.log ]]"
ck "17. le lanceur démarre le garde de veille avec son PID, après le garde polkit" \
  "grep -q '\"\$libexec_dir/omarchy-mint-sleep-lock-guard\" \"\$\$\" &' $REPO/overlay/libexec/omarchy-mint-session"
ck "18. vrai /etc/pam.d non modifié" "[[ \$( (ls -la /etc/pam.d; sha256sum /etc/pam.d/* 2>/dev/null) | sha256sum) == '$real_pam' ]]"

echo; echo "RÉSULTAT verrouillage : $pass PASS, $failc FAIL"
exit $((failc > 0))
