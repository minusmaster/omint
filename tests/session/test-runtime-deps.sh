#!/bin/bash
# Dépendances d'exécution (5j) : udiskie, appelé par l'autostart upstream via uwsm-app.
# Vérifie la liste fermée de versions.env, l'option --no-install-recommends de l'étape
# runtime-deps, l'exclusion de notification-daemon, le contrôle des simulations apt
# (sorties enregistrées, aucune transaction réelle) et la détection par le VRAI préflight
# (--quick, lecture seule) avec un faux dpkg-query (fakes-dpkg/). Aucun apt install, aucun sudo.
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
TESTS=$(dirname "$(readlink -f "$0")")
source "$REPO/versions.env"
source "$REPO/lib/runtime-deps.sh"
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }

echo "== Dépendances d'exécution (udiskie)"
listed=" ${RUNTIME_APT_REQUESTED[*]} ${RUNTIME_APT_PULLED[*]} "
ck "1. udiskie 2.5.2-2~build1 dans la liste demandée (versions.env)" "[[ ' ${RUNTIME_APT_REQUESTED[*]} ' == *' udiskie|2.5.2-2~build1 '* ]]"
ck "2. python3-docopt 0.6.2-6 seule dépendance entraînée admise" "[[ '${RUNTIME_APT_PULLED[*]}' == 'python3-docopt|0.6.2-6' ]]"
ck "3. notification-daemon absent des paquets à installer, présent dans les exclus" \
  "[[ \$listed != *notification-daemon* && ' ${RUNTIME_APT_EXCLUDED[*]} ' == *' notification-daemon '* ]]"
ck "4. arguments apt : version épinglée (udiskie=2.5.2-2~build1)" "[[ \$(runtime_apt_install_args) == 'udiskie=2.5.2-2~build1' ]]"
body=$(sed -n '/^step_runtime_deps()/,/^}/p' "$REPO/install.sh")
n_apt=$(grep -cE 'apt-get (-s |-y )*install' <<<"$body")
n_nir=$(grep -E 'apt-get (-s |-y )*install' <<<"$body" | grep -c -- '--no-install-recommends')
ck "5. étape runtime-deps : chaque apt-get install (simulation et réel, $n_apt) avec --no-install-recommends" "((n_apt >= 2 && n_nir == n_apt))"
# Hors commentaires, notification-daemon n'apparaît que dans les listes d'exclusion
# (RUNTIME_APT_EXCLUDED, FRESH_APT_EXCLUDED) et dans
# le libellé de l'étape (« sans notification-daemon ») : aucune liste de paquets à installer.
others=$(grep -nH 'notification-daemon' "$REPO/versions.env" "$REPO/install.sh" "$REPO"/lib/*.sh |
  grep -vE ':[0-9]+:[[:space:]]*#' | grep -vE 'RUNTIME_APT_EXCLUDED=\(notification-daemon\)|FRESH_APT_EXCLUDED=\(sway-notification-center dunst notification-daemon mako-notifier\)|sans notification-daemon\)"$')
ck "6. aucune liste d'installation du dépôt ne cite notification-daemon" "[[ -z \$others ]]"
fresh=" ${FRESH_APT_BUILD[*]} ${FRESH_APT_RUNTIME_LIBS[*]} ${FRESH_APT_TOOLS[*]} "
clash=$(for x in "${FRESH_APT_EXCLUDED[@]}" "${RUNTIME_APT_EXCLUDED[@]}"; do [[ $fresh == *" $x "* ]] && echo "$x"; done)
ck "6b. listes d'installation depuis zéro (FRESH_APT_*) : aucun démon de notifications exclu" "[[ -z '$clash' && \${#FRESH_APT_EXCLUDED[@]} -ge 4 ]]"
ck "7. justification : notification-daemon est bien une recommandation de udiskie (apt-cache)" \
  "LC_ALL=C apt-cache show 'udiskie=2.5.2-2~build1' 2>/dev/null | grep '^Recommends:' | grep -qw notification-daemon"

# Simulations : sortie réelle vérifiée le 2026-09-27, puis variantes non conformes.
ok_sim='NOTE: This is only a simulation!
Inst python3-docopt (0.6.2-6 Ubuntu:24.04/noble [all])
Inst udiskie (2.5.2-2~build1 Ubuntu:24.04/noble [all])
Conf python3-docopt (0.6.2-6 Ubuntu:24.04/noble [all])
Conf udiskie (2.5.2-2~build1 Ubuntu:24.04/noble [all])'
ck "8. simulation --no-install-recommends vérifiée : conforme" "[[ -z \$(runtime_apt_sim_problems <<<\"\$ok_sim\") ]]"
ck "9. simulation avec notification-daemon (recommandations) : refusée" \
  "runtime_apt_sim_problems <<<\"\$ok_sim
Inst notification-daemon (3.20.0-4build2 Ubuntu:24.04/noble [amd64])\" | grep -q 'notification-daemon (paquet exclu)'"
ck "10. simulation avec un autre paquet : refusée" \
  "runtime_apt_sim_problems <<<\"\$ok_sim
Inst gir1.2-appindicator3-0.1 (12.10.1 Ubuntu:24.04/noble [amd64])\" | grep -q 'hors liste'"
ck "11. version différente de l'épinglage : refusée" \
  "runtime_apt_sim_problems <<<'Inst udiskie (2.5.3-1 Ubuntu:24.04/noble [all])' | grep -q 'attendu 2.5.2-2~build1'"
ck "12. suppression ou mise à niveau : refusées" \
  "[[ \$(runtime_apt_sim_problems <<<'Remv foo [1.0]
Inst python3-docopt [0.6.2-5] (0.6.2-6 Ubuntu:24.04/noble [all])' | wc -l) == 2 ]]"

# Préflight réel (--quick, lecture seule), faux dpkg-query pour les trois paquets seulement.
F=$W/fake-dpkg; mkdir -p "$F"
pf() { # $1 = contenu du faux état dpkg ; affiche les lignes du préflight qui concernent les paquets
  printf '%s\n' "$1" >"$F/state"
  OMM_FAKE_DPKG=$F/state OMM_FAKE_DPKG_PKGS="udiskie python3-docopt notification-daemon" \
    PATH="$TESTS/fakes-dpkg:$PATH" "$REPO/scripts/omarchy-preflight.sh" --quick 2>&1 |
    grep -E 'udiskie|python3-docopt|notification-daemon' >"$F/out"
}
pf $'udiskie ii 2.5.2-2~build1\npython3-docopt ii 0.6.2-6\nnotification-daemon un'
ck "13. préflight, udiskie installé : PASS udiskie, python3-docopt, notification-daemon absent" \
  "grep -q 'PASS  paquet udiskie 2.5.2-2~build1' $F/out && grep -q 'PASS  paquet python3-docopt 0.6.2-6' $F/out && grep -q 'PASS  notification-daemon absent' $F/out && ! grep -q ÉCHEC $F/out"
pf $'python3-docopt un\nnotification-daemon un'
ck "14. préflight, udiskie absent : ÉCHEC signalé (renvoi à runtime-deps)" \
  "grep -q 'ÉCHEC paquet udiskie : « absent » au lieu de 2.5.2-2~build1 (install.sh --step runtime-deps)' $F/out"
pf $'udiskie ii 2.5.1-1\npython3-docopt ii 0.6.2-6\nnotification-daemon un'
ck "15. préflight, autre version de udiskie : ÉCHEC" "grep -q 'ÉCHEC paquet udiskie : « 2.5.1-1 »' $F/out"
pf $'udiskie ii 2.5.2-2~build1\npython3-docopt ii 0.6.2-6\nnotification-daemon ii 3.20.0-4build2'
ck "16. préflight, notification-daemon installé : ÉCHEC" "grep -q 'ÉCHEC notification-daemon installé' $F/out"

echo; echo "RÉSULTAT dépendances d'exécution : $pass PASS, $failc FAIL"
exit $((failc > 0))
