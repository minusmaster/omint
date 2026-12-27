#!/bin/bash
# Panneau d'énergie : VRAI overlay/bin/omarchy-battery-status (et upstream pour comparaison)
# avec un faux upower (sortie en locale C, ou fr si LC_ALL n'est pas C, comme le vrai) et un
# faux /sys/class/power_supply (OMARCHY_POWER_SUPPLY_PATH, prévu par upstream).
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
source "$REPO/versions.env"
UP=$REPO/build/omarchy-${OMARCHY_TAG}
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }

F=$W/battery; rm -rf "$F"; mkdir -p "$F/bin"
# Faux upower : -e liste les objets de $F/scenario/objects ; -i X affiche $F/scenario/X.txt
# en remplaçant le point décimal par une virgule hors locale C (comportement du vrai upower).
cat >"$F/bin/upower" <<'EOS'
#!/bin/bash
S=$OMM_FAKE_UPOWER
case $1 in
  -e) cat "$S/objects" ;;
  -i) f="$S/$(basename "$2").txt"; [[ -f $f ]] || exit 1
      if [[ ${LC_ALL:-} == C ]]; then cat "$f"; else sed -E 's/([0-9])\.([0-9])/\1,\2/g' "$f"; fi ;;
esac
EOS
chmod 755 "$F/bin/upower"

# scénario : nom, liste de BAT (nom:capacity:power_now:cycle_count), texte DisplayDevice
mk() {
  local s=$F/$1; shift; mkdir -p "$s/sys/AC"
  echo Mains >"$s/sys/AC/type"; echo "$AC" >"$s/sys/AC/online"
  : >"$s/objects"
  for b in $BATS; do
    IFS=: read -r name cap pw cyc <<<"$b"
    mkdir -p "$s/sys/$name"; echo "$cap" >"$s/sys/$name/capacity"
    echo "$pw" >"$s/sys/$name/power_now"; echo "$cyc" >"$s/sys/$name/cycle_count"
    echo 0 >"$s/sys/$name/charge_control_start_threshold"; echo 100 >"$s/sys/$name/charge_control_end_threshold"
    echo "/org/freedesktop/UPower/devices/battery_$name" >>"$s/objects"
    printf '  native-path:          %s\n  state:               %s\n  energy-full:         %s Wh\n  energy-rate:         0 W\n  percentage:          %s%%\n' \
      "$name" "${STATES[$name]}" "${FULL[$name]}" "$cap" >"$s/battery_$name.txt"
  done
  echo /org/freedesktop/UPower/devices/line_power_AC >>"$s/objects"
  if [[ -n $DISPLAY_TXT ]]; then
    echo /org/freedesktop/UPower/devices/DisplayDevice >>"$s/objects"
    printf '%s\n' "$DISPLAY_TXT" >"$s/DisplayDevice.txt"
  fi
}
run() { # $1 scénario, $2 script, reste : arguments
  local s=$F/$1 script=$2 num=(); shift 2
  # Script d'origine (comparaison) : LC_NUMERIC=C pour un résultat indépendant de l'awk installé.
  # Avec mawk (awk par défaut de Mint) en locale fr, il écrit « 30,5 » et sa sortie varie ; gawk
  # (X250) utilise toujours le point. Le script omarchy-mint, lui, reste testé en locale fr pure :
  # il fixe LC_NUMERIC=C lui-même.
  [[ $script == "$UP/"* ]] && num=(LC_NUMERIC=C)
  env -u LC_ALL LANG=fr_FR.UTF-8 "${num[@]}" PATH="$F/bin:$PATH" OMM_FAKE_UPOWER="$s" OMARCHY_POWER_SUPPLY_PATH="$s/sys" "$script" "$@"
}
field() { awk -F'\t' -v k="$1" '$1 == k { print $2 }'; }

# 1. X250 : BAT0 interne pleine (inactive), BAT1 externe en charge (relevé réel du 2026-10-07).
declare -A STATES=([BAT0]=fully-charged [BAT1]=charging) FULL=([BAT0]=15.66 [BAT1]=65.55)
AC=1 BATS="BAT0:97:0:0 BAT1:49:30503000:0" DISPLAY_TXT='  state:               charging
  energy-full:         81.97 Wh
  energy-rate:         30.49 W
  time to full:        1.1 hours
  percentage:          57.7894%'
mk x250
# 2. une seule batterie, en décharge, cycles fournis par le noyau.
declare -A STATES=([BAT0]=discharging) FULL=([BAT0]=50.2)
AC=0 BATS="BAT0:42:7250000:312" DISPLAY_TXT='  state:               discharging
  energy-full:         50.2 Wh
  energy-rate:         7.25 W
  time to empty:       2.9 hours
  percentage:          42%'
mk single
# 3. une seule batterie, sans DisplayDevice dans « upower -e » (repli sur la batterie).
DISPLAY_TXT='' mk nodisplay

mint=$REPO/overlay/bin/omarchy-battery-status
x=$(run x250 "$mint" --shell); u=$(run x250 "$UP/bin/omarchy-battery-status" --shell)
ck "1. upstream (reproduction) : X250 → 1re batterie seule, « holding », 0W, 15Wh" \
  "[[ \$(field state <<<\"\$u\") == holding && \$(field rate <<<\"\$u\") == 0W && \$(field size <<<\"\$u\") == 15Wh ]]"
ck "2. X250 : pourcentage et état de l'ensemble (58 %, charging)" \
  "[[ \$(field percentage <<<\"\$x\") == 57% && \$(field state <<<\"\$x\") == charging ]]"
ck "3. X250 : capacité totale 81Wh, puissance = somme des power_now (30.5W)" \
  "[[ \$(field size <<<\"\$x\") == 81Wh && \$(field rate <<<\"\$x\") == 30.5W ]]"
ck "4. locale fr : « 1,1 hours » → 1h 6m (upstream : 1h)" \
  "[[ \$(field time <<<\"\$x\") == '1h 6m' ]]"
ck "5. cycle_count = 0 : ligne cycles absente (panneau : « — »)" "! grep -q '^cycles' <<<\"\$x\""
s=$(run single "$mint" --shell); su=$(run single "$UP/bin/omarchy-battery-status" --shell)
ck "6. une batterie : même pourcentage, état, puissance, capacité, cycles qu'upstream" \
  "[[ \$(grep -v '^time' <<<\"\$s\") == \$(grep -v '^time' <<<\"\$su\") ]]"
ck "7. une batterie : durée 2h 53m (arrondi d'upstream), cycles 312" \
  "[[ \$(field time <<<\"\$s\") == '2h 53m' && \$(field cycles <<<\"\$s\") == 312 ]]"
n=$(run nodisplay "$mint" --shell)
ck "8. sans DisplayDevice : repli sur la batterie (42%, discharging)" \
  "[[ \$(field percentage <<<\"\$n\") == 42% && \$(field state <<<\"\$n\") == discharging ]]"
ck "9. sortie texte : « Battery 57%  ·  1h 6m to full  · <icône> 30.5W / 81Wh »" \
  "[[ \$(run x250 \"$mint\") == 'Battery 57%  ·  1h 6m to full  ·  '?' 30.5W / 81Wh' ]]"

echo; echo "RÉSULTAT batterie : $pass PASS, $failc FAIL"
exit $((failc > 0))
