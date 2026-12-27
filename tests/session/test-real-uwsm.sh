#!/bin/bash
# Chaîne RÉELLE : lanceur → VRAI /usr/bin/uwsm 0.26.4 → wayland-wm@….service →
# VRAI « uwsm aux exec » → lanceur de compositeur → VRAI /usr/bin/start-hyprland →
# FAUX Hyprland (tests/session/fakes-hyprland), qui enregistre ce qu'il reçoit.
# Premier lancement réel (2026-09-27) : Hyprland avait reçu « --watchdog-fd 4 » sans « -c »
# et chargé ~/.config/hypr/hyprland.conf. Ce test échoue sur cette ancienne chaîne.
#
# Appelé par tests/session/run.sh : gestionnaire systemd --user isolé + bus D-Bus privé
# ($OMM_TEST_WORK/run3), lanceur à préfixe substitué ($OMM_TEST_WORK/prefix-real) dont le
# lanceur de compositeur appelle le VRAI /usr/bin/start-hyprland.
W=${OMM_TEST_WORK:?}; TESTS=${OMM_TEST_DIR:?}; REPO=${OMM_TEST_REPO:?}
P=$W/prefix-real; R=$W/run3; H=$W/home-real
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }
c() { env -i PATH=/usr/bin:/bin XDG_RUNTIME_DIR=$R/rt DBUS_SESSION_BUS_ADDRESS=unix:path=$R/rt/bus LC_ALL=C systemctl --user --no-pager "$@"; }
FL=$R/rt/fake-hyprland
config=$H/.config/hypr-omarchy/hyprland.lua

echo "== Chaîne réelle : vrai uwsm → vrai start-hyprland → faux Hyprland"
# HOME de test : configuration Omarchy + appâts ~/.config/hypr + ~/.profile qui préfixe le PATH.
rm -rf "$H"; mkdir -p "$H/.config/hypr" "$H/bin"
cp -r "$REPO/config/hypr-omarchy" "$REPO/config/omarchy" "$H/.config/"
printf '# APPÂT omarchy-mint : ce fichier ne doit JAMAIS être chargé\nceci = n est pas = valide\n' >"$H/.config/hypr/hyprland.conf"
printf 'error("APPAT omarchy-mint : ~/.config/hypr/hyprland.lua a ete charge")\n' >"$H/.config/hypr/hyprland.lua"
printf 'PATH="$HOME/bin:$PATH"\n' >"$H/.profile"
bait_sha=$(cat "$H/.config/hypr/hyprland.conf" "$H/.config/hypr/hyprland.lua" | sha256sum)

# PATH du test : faux Hyprland en tête ; vrais uwsm, systemctl… ; AUCUN vrai Hyprland.
SB=$W/sysbin-nohyprland; mkdir -p "$SB"
for x in /usr/bin/* /bin/*; do n=${x##*/}; case $n in Hyprland | hyprland | Hyprland-*) continue ;; esac; [[ -e $SB/$n ]] || ln -s "$x" "$SB/$n"; done
TP=$TESTS/fakes-hyprland:$SB
res_h=$(env -i PATH=$TP sh -c 'command -v Hyprland'); res_u=$(readlink -f "$(env -i PATH=$TP sh -c 'command -v uwsm')")
if [[ $res_h != "$TESTS/fakes-hyprland/Hyprland" || $res_u != /usr/bin/uwsm ]]; then
  echo "ARRÊT : PATH de test non sûr (Hyprland=$res_h, uwsm=$res_u)"; exit 1
fi
ck "PATH de test : faux Hyprland seul accessible, uwsm = VRAI /usr/bin/uwsm" "true"
hyprland_before=$(pgrep -xc Hyprland); dumps_before=$(coredumpctl list --no-pager 2>/dev/null | grep -c '/Hyprland$' || true)

# Lancement du lanceur (signaux par défaut, comme sous LightDM ou un TTY).
# XDG_SESSION_ID/XDG_SEAT/XDG_VTNR fictifs, comme après une connexion TTY : sans eux, uwsm
# interroge logind (ListSessionsEx, refusé par logind 255) ; avec eux, il ne le contacte pas.
env -i --default-signal=INT HOME=$H USER=$(id -un) LOGNAME=$(id -un) SHELL=/bin/bash LANG=C.UTF-8 \
  XDG_SESSION_ID=omm-test XDG_SEAT=seat0 XDG_VTNR=99 XDG_SESSION_TYPE=tty XDG_SESSION_CLASS=user \
  XDG_RUNTIME_DIR=$R/rt DBUS_SESSION_BUS_ADDRESS=unix:path=$R/rt/bus PATH=$TP \
  "$P/libexec/omarchy-mint-session" >"$W/real-launcher.log" 2>&1 &
lp=$!
for _ in $(seq 120); do [[ $(cat "$FL/state" 2>/dev/null) == started ]] && break; kill -0 $lp 2>/dev/null || break; sleep 0.5; done
ck "session démarrée par le vrai uwsm (faux Hyprland prêt)" "[[ \$(cat $FL/state 2>/dev/null) == started ]]"

exec_start=$(c cat 'wayland-wm@start\x2dhyprland.service' 2>/dev/null | grep '^ExecStart=' | tail -1)
echo "     ExecStart généré : ${exec_start:-<absent>}"
ck "ExecStart généré par uwsm : lanceur de compositeur Mint, sans argument (rien à perdre)" \
  "[[ \"\$exec_start\" == 'ExecStart=/usr/bin/uwsm aux exec -- %I $P/libexec/start-hyprland' ]]"
echo "     start-hyprland reçoit : $(paste -sd' ' "$FL/parent.argv" 2>/dev/null)"
ck "le VRAI start-hyprland reçoit « -- -c <hypr-omarchy/hyprland.lua> »" \
  "[[ \"\$(paste -sd'|' $FL/parent.argv 2>/dev/null)\" == '/usr/bin/start-hyprland|--|-c|$config' ]]"
echo "     Hyprland reçoit       : $(paste -sd' ' "$FL/hyprland.argv" 2>/dev/null)"
ck "Hyprland reçoit « -c $config »" \
  "[[ \"\$(paste -sd' ' $FL/hyprland.argv 2>/dev/null)\" =~ ^--watchdog-fd\ [0-9]+\ -c\ $config\$ ]]"
ck "aucun argument de Hyprland ne vise ~/.config/hypr/ ; appâts intacts" \
  "! grep -q '/\.config/hypr/' $FL/hyprland.argv && [[ \$(cat $H/.config/hypr/hyprland.conf $H/.config/hypr/hyprland.lua | sha256sum) == '$bait_sha' ]]"
echo "     PATH de Hyprland : $(cut -c1-160 "$FL/hyprland.path" 2>/dev/null)…"
ck "PATH de Hyprland : couche Mint puis upstream EN TÊTE malgré ~/.profile (\$HOME/bin)" \
  "[[ \$(cat $FL/hyprland.path 2>/dev/null) == $P/bin:$P/upstream/v4.0.4/bin:* ]]"

# La configuration réellement transmise est valide, et les appâts ne sont pas lus.
cfg_arg=$(sed -n '/^-c$/{n;p}' "$FL/hyprland.argv" 2>/dev/null)
vr=$W/verify-rt; mkdir -p "$vr"; chmod 700 "$vr"
if [[ -n $cfg_arg ]]; then
  vout=$(env -i HOME=$H XDG_RUNTIME_DIR=$vr PATH=/usr/bin:/bin OMARCHY_PATH=$P/upstream/v4.0.4 \
    timeout 60 /usr/bin/Hyprland --verify-config -c "$cfg_arg" 2>&1)
else
  vout="(aucun -c transmis à Hyprland : il chargerait ~/.config/hypr/hyprland.conf)"
fi
ck "Hyprland --verify-config sur la configuration transmise : « config ok », appâts non lus" \
  "grep -q '^config ok' <<<\"\$vout\" && ! grep -qi 'APPAT' <<<\"\$vout\""

# Arrêt comme un TERM de fin de session, puis restauration par le lanceur.
kill -TERM $lp 2>/dev/null; for _ in $(seq 60); do kill -0 $lp 2>/dev/null || break; sleep 0.5; done
wait $lp 2>/dev/null; rc=$?
echo "     code du lanceur après TERM : $rc"
ck "arrêt : faux Hyprland arrêté, lanceur terminé" "[[ \$(cat $FL/state 2>/dev/null) == stopped ]] && ! kill -0 $lp 2>/dev/null"
ck "nettoyage : variable, masque XDG, compléments et état retirés" \
  "! c show-environment | grep -q '^OMARCHY_MINT_SESSION=' && [[ \$(c show -p LoadState --value xdg-desktop-autostart.target) == loaded ]] && ! ls $R/rt/systemd/user/*.service.d/50-omarchy-mint-session.conf >/dev/null 2>&1 && [[ ! -e $R/rt/omarchy-mint/session-state ]]"
sleep 1
ck "aucun vrai Hyprland lancé (processus et vidages inchangés), aucun faux restant" \
  "[[ \$(pgrep -xc Hyprland) == $hyprland_before && \$(coredumpctl list --no-pager 2>/dev/null | grep -c '/Hyprland\$' || true) == $dumps_before ]] && ! pgrep -f '$TESTS/fakes-hyprland/Hyprland' >/dev/null"

echo; echo "RÉSULTAT chaîne réelle : $pass PASS, $failc FAIL"
exit $((failc > 0))
