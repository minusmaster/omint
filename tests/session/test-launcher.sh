#!/bin/bash
# Tests du lanceur overlay/libexec/omarchy-mint-session (phase 4b-4, 92 contrôles).
# Appelé par tests/session/run.sh, qui prépare OMM_TEST_WORK (dossier temporaire)
# et démarre le gestionnaire systemd --user ISOLÉ dans $OMM_TEST_WORK/run.
W=${OMM_TEST_WORK:?}; F=${OMM_TEST_FAKES:?}; R=$W/run; H=$W/home
pass=0; failc=0
# Garde-fou : le vrai uwsm (installé en phase 5a) ne doit JAMAIS être appelé.
if [[ $(env -i PATH=$F:/usr/bin:/bin sh -c 'command -v uwsm') != "$F/uwsm" ]]; then
  echo "ARRÊT : le PATH des tests ne résout pas uwsm vers le faux uwsm ($F/uwsm)"; exit 1
fi
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; failc=$((failc+1)); fi; }
c() { env -i PATH=/usr/bin:/bin XDG_RUNTIME_DIR=$R/rt LC_ALL=C systemctl --user --no-pager "$@"; }
st() { c show -p ActiveState --value "$1"; }
launch() { # $1=log ; reste = variables
  local L=$1; shift; rm -rf "$L"; mkdir -p "$L"
  env -i HOME=$H USER=$(id -un) LANG=C.UTF-8 XDG_RUNTIME_DIR=$R/rt FAKE_LOG=$L PATH=$F:/usr/bin:/bin "$@" \
    $W/prefix/libexec/omarchy-mint-session 2>"$L/stderr"; echo $? > "$L/rc"; }
reset_all() { # état propre
  c stop docker-sim.service hypridle.service swaync.service waybar.service >/dev/null 2>&1
  c reset-failed >/dev/null 2>&1; c unmask --runtime xdg-desktop-autostart.target >/dev/null 2>&1
  c unset-environment OMARCHY_MINT_SESSION XDG_CURRENT_DESKTOP >/dev/null 2>&1
  c set-environment WAYLAND_DISPLAY=wayland-1; }
prepare() { # $1 hypridle $2 swaync $3 waybar (1=actif)
  reset_all
  [[ $3 == 1 ]] && c start docker-sim.service waybar.service
  [[ $1 == 1 ]] && c start hypridle.service
  [[ $2 == 1 ]] && c start swaync.service; true; }
clean_after() { # contrôles communs après la sortie
  ck "$1 : masque temporaire retiré / état XDG initial ($2)" "[[ \$(c show -p LoadState --value xdg-desktop-autostart.target) == $2 ]]"
  ck "$1 : compléments runtime supprimés" "! ls $R/rt/systemd/user/*.service.d/50-omarchy-mint-session.conf >/dev/null 2>&1"
  ck "$1 : OMARCHY_MINT_SESSION retiré de systemd" "! c show-environment | grep -q '^OMARCHY_MINT_SESSION='"
  ck "$1 : fichier d'état supprimé" "[[ ! -e $R/rt/omarchy-mint/session-state ]]"; }
exp_state() { [[ $1 == 1 ]] && echo active || echo inactive; }

echo "== 1. Nominal : 3 services arrêtés (+ rejeu 4b-1 : commande, environnement)"
prepare 0 0 0; L=$W/log/nominal; launch $L
ck "code 0" "[[ \$(cat $L/rc) == 0 ]]"
ck "commande uwsm exacte (lanceur de compositeur par chemin absolu, sans argument)" "[[ \"\$(tr '\n' '|' < $L/uwsm.argv)\" == 'start|-e|-D|Hyprland|-N|Hyprland (Omarchy)|--|$W/prefix/libexec/start-hyprland|' ]]"
ck "start-hyprland reçoit -- -c hypr-omarchy/hyprland.lua (écrit par le lanceur de compositeur)" "[[ \"\$(tr '\n' '|' < $L/start-hyprland.argv)\" == '--|-c|$H/.config/hypr-omarchy/hyprland.lua|' ]]"
ck "OMARCHY_PATH" "tr '\0' '\n' < $L/uwsm.env | grep -qx 'OMARCHY_PATH=$W/prefix/upstream/v4.0.4'"
ck "OMARCHY_MINT_SESSION=1 (processus)" "tr '\0' '\n' < $L/uwsm.env | grep -qx 'OMARCHY_MINT_SESSION=1'"
ck "PATH : couche Mint puis upstream en tête" "tr '\0' '\n' < $L/uwsm.env | grep -q '^PATH=$W/prefix/bin:$W/prefix/upstream/v4.0.4/bin:'"
ck "FONTCONFIG_FILE" "tr '\0' '\n' < $L/uwsm.env | grep -qx 'FONTCONFIG_FILE=$H/.config/omarchy/fontconfig/fonts.conf'"
ck "pendant : 0 app XDG, 3 services inactifs, target masqué, variable systemd posée" "grep -q '^apps=0$' $L/during && grep -q '^xdg=masked$' $L/during && grep -q '^env=1$' $L/during && ! grep -qE '^(hypridle|swaync|waybar)=active' $L/during"
ck "après : aucun service démarré" "[[ \$(st hypridle.service)\$(st swaync.service)\$(st waybar.service) == inactiveinactiveinactive ]]"
clean_after nominal loaded
ck "aucune référence à ~/.config/hypr/hyprland.lua" "! grep -rq '\.config/hypr/hyprland.lua' $L/uwsm.argv $L/start-hyprland.argv && [[ ! -e $H/.config/hypr ]]"

echo "== 2. Combinaisons d'états initiaux (hypridle swaync waybar)"
for h in 0 1; do for s in 0 1; do for w in 0 1; do
  prepare $h $s $w; n="h$h-s$s-w$w"; L=$W/log/$n; before="$(st hypridle.service)$(st swaync.service)$(st waybar.service)"; launch $L
  if [[ $w == 1 ]]; then   # waybar actif => graphical-session.target actif (Requisite=) => uwsm refuserait
    ck "$n : refus explicite (code 1, uwsm non appelé)" "[[ \$(cat $L/rc) == 1 && ! -e $L/uwsm.argv ]] && grep -q 'session graphique systemd est déjà active' $L/stderr"
    ck "$n : rien modifié (services identiques à avant : $before ; pas de masque)" "[[ \$(st hypridle.service)\$(st swaync.service)\$(st waybar.service) == $before && \$(c show -p LoadState --value xdg-desktop-autostart.target) == loaded ]]"
  else
    ck "$n : code 0 ; pendant la session aucun des 3 actif" "[[ \$(cat $L/rc) == 0 ]] && ! grep -qE '^(hypridle|swaync|waybar)=active' $L/during"
    ck "$n : après, seuls les initialement actifs restaurés" "[[ \$(st hypridle.service) == \$(exp_state $h) && \$(st swaync.service) == \$(exp_state $s) && \$(st waybar.service) == inactive ]]"
    clean_after $n loaded
  fi
done; done; done

echo "== 3. swaync initialement en échec (failed) : jamais redémarré"
reset_all; mkdir -p $R/rt/systemd/user/swaync.service.d; printf '[Service]\nExecStart=\nExecStart=/bin/false\nRestart=no\n' > $R/rt/systemd/user/swaync.service.d/zz-test-fail.conf
c daemon-reload; c start swaync.service 2>/dev/null; rm -rf $R/rt/systemd/user/swaync.service.d; c daemon-reload
ck "swaync failed avant" "[[ \$(st swaync.service) == failed ]]"
L=$W/log/failed; launch $L
ck "après : swaync non redémarré (\$(st swaync.service))" "[[ \$(st swaync.service) != active ]]"
clean_after failed loaded

echo "== 4. Target XDG initialement masqué : reste masqué"
reset_all; c mask --runtime xdg-desktop-autostart.target >/dev/null; c start hypridle.service
L=$W/log/premasked; launch $L
ck "code 0, masqué pendant" "[[ \$(cat $L/rc) == 0 ]] && grep -q '^xdg=masked$' $L/during"
ck "après : toujours masqué (non démasqué)" "[[ \$(c show -p LoadState --value xdg-desktop-autostart.target) == masked && -L $R/rt/systemd/user/xdg-desktop-autostart.target ]]"
ck "après : hypridle restauré" "[[ \$(st hypridle.service) == active ]]"
c unmask --runtime xdg-desktop-autostart.target >/dev/null

echo "== 5. Échec d'uwsm (code 7) et de start-hyprland (code 5)"
prepare 1 1 0; L=$W/log/uwsm-fail; launch $L FAKE_UWSM_RC=7
ck "uwsm : code 7 conservé" "[[ \$(cat $L/rc) == 7 ]]"
ck "uwsm : hypridle et swaync restaurés" "[[ \$(st hypridle.service)\$(st swaync.service) == activeactive ]]"
clean_after uwsm-fail loaded
prepare 0 1 0; L=$W/log/sh-fail; launch $L FAKE_SH_RC=5
ck "start-hyprland : code 5 conservé" "[[ \$(cat $L/rc) == 5 ]]"
ck "start-hyprland : swaync restauré, hypridle non démarré" "[[ \$(st swaync.service) == active && \$(st hypridle.service) == inactive ]]"
clean_after sh-fail loaded

echo "== 6. Signaux TERM et INT pendant la session"
for sig in TERM INT; do
  prepare 0 1 0; L=$W/log/sig-$sig; rm -rf $L; mkdir -p $L
  # --default-signal : comme LightDM, le lanceur démarre avec INT non ignoré
  # (un & de script l'ignorerait, ce qui fausserait le test).
  env -i --default-signal=INT HOME=$H USER=$(id -un) LANG=C.UTF-8 XDG_RUNTIME_DIR=$R/rt FAKE_LOG=$L FAKE_SH_SLEEP=60 PATH=$F:/usr/bin:/bin \
    $W/prefix/libexec/omarchy-mint-session 2>$L/stderr & lp=$!
  sleep 4; t0=$(date +%s); kill -$sig $lp; wait $lp; echo $? > $L/rc; t1=$(date +%s)
  exp=143   # TERM transmis à uwsm dans les deux cas
  ck "$sig : code d'uwsm transmis ($exp) en $((t1-t0)) s" "[[ \$(cat $L/rc) == $exp ]] && grep -q 'uwsm TERM' $L/events"
  ck "$sig : swaync restauré" "[[ \$(st swaync.service) == active ]]"
  clean_after sig-$sig loaded
done

echo "== 7. Reprise après arrêt brutal (SIGKILL du lanceur)"
prepare 0 0 0; L=$W/log/kill; rm -rf $L; mkdir -p $L
env -i HOME=$H USER=$(id -un) LANG=C.UTF-8 XDG_RUNTIME_DIR=$R/rt FAKE_LOG=$L FAKE_SH_SLEEP=60 PATH=$F:/usr/bin:/bin \
  $W/prefix/libexec/omarchy-mint-session 2>$L/stderr & lp=$!
sleep 4; kill -KILL $lp; pkill -f "$F/uwsm"; pkill -f "$F/start-hyprland"; sleep 1
c start --job-mode=replace-irreversibly wayland-session-shutdown.target >/dev/null 2>&1; c unset-environment XDG_CURRENT_DESKTOP
ck "restes après SIGKILL : masque + état + variable" "[[ -e $R/rt/omarchy-mint/session-state && \$(c show -p LoadState --value xdg-desktop-autostart.target) == masked ]] && c show-environment | grep -q OMARCHY_MINT_SESSION"
L=$W/log/recover; launch $L
ck "lancement suivant : reprise signalée, code 0" "[[ \$(cat $L/rc) == 0 ]] && grep -q 'non restauré' $L/stderr"
clean_after recover loaded

echo "== 8. graphical-session.target : A actif (Docker Desktop simulé) / B inactif"
# Cas A : le refus doit précéder TOUTE écriture (5f) : ni polices de session, ni état,
# ni compléments, ni variable, ni masque, ni arrêt de service, ni uwsm.
treeA() { find "$H" "$R/rt/systemd/user" "$R/rt/omarchy-mint" -printf '%p %y %s %T@\n' 2>/dev/null | sort; }
reset_all; rm -rf "$H/.config/omarchy/fontconfig"
c start docker-sim.service waybar.service hypridle.service swaync.service
before_tree=$(treeA); L=$W/log/gst-active; launch $L
after_units="$(st hypridle.service)$(st swaync.service)$(st waybar.service)$(st docker-sim.service)$(st graphical-session.target)"
a_ok=0
if [[ ! -e $H/.config/omarchy/fontconfig && $(treeA) == "$before_tree" && $after_units == activeactiveactiveactiveactive &&
  $(c show -p LoadState --value xdg-desktop-autostart.target) == loaded ]] && ! c show-environment | grep -q '^OMARCHY_MINT_SESSION='; then
  a_ok=1
else
  echo "   diagnostic A : fontconfig=$([[ -e $H/.config/omarchy/fontconfig ]] && echo CRÉÉ || echo absent) services=$after_units"
  diff <(printf '%s\n' "$before_tree") <(treeA) | head -5 | sed 's/^/   /'
fi
ck "A actif : code 1, message citant docker-sim.service, uwsm non appelé" "[[ \$(cat $L/rc) == 1 && ! -e $L/uwsm.argv ]] && grep -q 'docker-sim.service' $L/stderr"
ck "A actif : rien écrit ni arrêté (fontconfig non créé, HOME et runtime inchangés, 5 unités actives, ni masque ni variable)" "[[ $a_ok == 1 ]]"
reset_all; sleep 1; L=$W/log/gst-inactive; launch $L
ck "B inactif : démarrage normal (code 0), polices de session générées, nettoyage complet" "[[ \$(st graphical-session.target) == inactive && \$(cat $L/rc) == 0 && -f $H/.config/omarchy/fontconfig/fonts.conf && ! -e $R/rt/omarchy-mint/session-state ]] && ! c show-environment | grep -q '^OMARCHY_MINT_SESSION='"

echo "== 9. Erreurs préalables de 4b-1 (aucune modification)"
reset_all; mv $W/prefix/upstream/v4.0.4 $W/prefix/upstream/off; L=$W/log/e1; launch $L; mv $W/prefix/upstream/off $W/prefix/upstream/v4.0.4
ck "Omarchy absent : code 1, message" "[[ \$(cat $L/rc) == 1 ]] && grep -q 'Omarchy absent' $L/stderr && [[ ! -e $L/uwsm.argv ]]"
mv $H/.config/hypr-omarchy $H/.config/off; L=$W/log/e2; launch $L; mv $H/.config/off $H/.config/hypr-omarchy
ck "configuration absente : code 1, message" "[[ \$(cat $L/rc) == 1 ]] && grep -q 'configuration absente' $L/stderr"
# Depuis la phase 5a, le vrai uwsm est installé dans /usr/bin : le PATH de ce test ne
# doit contenir AUCUN uwsm (liens vers /usr/bin et /bin, commandes uwsm exclues).
mkdir -p $W/fakes-nouwsm $W/sysbin-nouwsm; cp $F/{logger,start-hyprland} $W/fakes-nouwsm/; L=$W/log/e3; rm -rf $L; mkdir -p $L
for x in /usr/bin/* /bin/*; do n=${x##*/}; case $n in uwsm|uwsm-*|uuctl) continue ;; esac; [[ -e $W/sysbin-nouwsm/$n ]] || ln -s "$x" "$W/sysbin-nouwsm/$n"; done
if env -i PATH=$W/fakes-nouwsm:$W/sysbin-nouwsm sh -c 'command -v uwsm' >/dev/null; then echo "  ARRÊT : un uwsm reste accessible dans le PATH du test"; exit 1; fi
env -i HOME=$H XDG_RUNTIME_DIR=$R/rt FAKE_LOG=$L PATH=$W/fakes-nouwsm:$W/sysbin-nouwsm $W/prefix/libexec/omarchy-mint-session 2>$L/stderr; echo $? > $L/rc
ck "uwsm absent : code 1, message" "[[ \$(cat $L/rc) == 1 ]] && grep -q \"uwsm n'est pas installé\" $L/stderr"
ck "erreurs préalables : aucun masque ni variable" "[[ \$(c show -p LoadState --value xdg-desktop-autostart.target) == loaded ]] && ! c show-environment | grep -q OMARCHY_MINT_SESSION"

echo; echo "RÉSULTAT : $pass PASS, $failc FAIL"
exit $((failc > 0))
