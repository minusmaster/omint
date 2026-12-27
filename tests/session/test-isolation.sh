#!/bin/bash
# Rejeu du banc 4b-2 : isolation par ConditionEnvironment + masque temporaire,
# SANS le lanceur (mécanismes systemd seuls, 8 contrôles).
# Appelé par tests/session/run.sh ; le gestionnaire systemd --user ISOLÉ tourne
# dans $OMM_TEST_WORK/run2 avec les unités de $OMM_TEST_WORK/units-4b2
# (compléments de test <unité>.d/omarchy-mint.conf).
W=${OMM_TEST_WORK:?}; R=$W/run2
expected=$(cat "$W/expected-apps")
p=0; f=0
ck() { if eval "$2"; then echo "  PASS  $1"; p=$((p + 1)); else echo "  FAIL  $1"; f=$((f + 1)); fi; }
c() { env -i PATH=/usr/bin:/bin XDG_RUNTIME_DIR=$R/rt LC_ALL=C systemctl --user --no-pager "$@"; }
st() { c show -p ActiveState --value "$1"; }
act() { c list-units --state=active --no-legend 'app-*@autostart.service' | wc -l; }
W8=wayland-session@hyprland.desktop.target
session_start() { c set-environment XDG_CURRENT_DESKTOP=Hyprland WAYLAND_DISPLAY=wayland-1 "$@"; c start --no-block $W8; sleep 2; }
session_stop() { c start --job-mode=replace-irreversibly wayland-session-shutdown.target >/dev/null 2>&1; sleep 1; c unset-environment XDG_CURRENT_DESKTOP WAYLAND_DISPLAY; }

echo "== Rejeu 4b-2 (démarrages XDG attendus sur cette machine : $expected)"
session_start
ck "A1 compléments sans variable : $expected apps + 3 services" "[[ \$(act) == $expected && \$(st hypridle)\$(st swaync)\$(st waybar) == activeactiveactive ]]"
session_stop
c set-environment OMARCHY_MINT_SESSION=1; c mask --runtime xdg-desktop-autostart.target >/dev/null 2>&1; session_start
ck "B variable + masque : 0 app, 3 services ignorés, session active" "[[ \$(act) == 0 && \$(st hypridle)\$(st swaync)\$(st waybar) == inactiveinactiveinactive && \$(st $W8) == active ]]"
c start swaync.service
ck "B' démarrage de swaync pendant la session : inactif" "[[ \$(st swaync) == inactive ]]"
session_stop; c unmask --runtime xdg-desktop-autostart.target >/dev/null 2>&1; c unset-environment OMARCHY_MINT_SESSION
ck "C restauration : target chargé, variable absente" "[[ \$(c show -p LoadState --value xdg-desktop-autostart.target) == loaded ]] && ! c show-environment | grep -q OMARCHY"
session_start
ck "A2 après restauration : $expected apps + 3 services" "[[ \$(act) == $expected && \$(st waybar) == active ]]"
session_stop
c set-environment WAYLAND_DISPLAY=wayland-1; c start swaync.service; pid=$(c show -p MainPID --value swaync)
c set-environment OMARCHY_MINT_SESSION=1; c mask --runtime xdg-desktop-autostart.target >/dev/null 2>&1; session_start
ck "D2 swaync actif avant : continue (même PID) — limite connue, traitée par le lanceur" "[[ \$(c show -p MainPID --value swaync) == $pid ]]"
kill -9 "$pid"; sleep 1.5
ck "D3 swaync tué : relancé par Restart= — limite connue, traitée par le lanceur" "[[ \$(st swaync) == active ]]"
session_stop; c stop swaync.service hypridle.service waybar.service; session_start
ck "D4 arrêt explicite avant la session : aucun des 3 actif" "[[ \$(st hypridle)\$(st swaync)\$(st waybar) == inactiveinactiveinactive ]]"
session_stop; c unmask --runtime xdg-desktop-autostart.target >/dev/null 2>&1; c unset-environment OMARCHY_MINT_SESSION WAYLAND_DISPLAY
echo; echo "RÉSULTAT 4b-2 : $p PASS, $f FAIL"
exit $((f > 0))
