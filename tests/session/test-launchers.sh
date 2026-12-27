#!/bin/bash
# Lanceurs d'applications de la couche Mint (5l) : VRAIS overlay/bin/omarchy-launch-browser,
# omarchy-launch-webapp, omarchy-launch-nautilus(-cwd), omarchy-launch-spotify, omacalc,
# omawrite, avec de faux uwsm-app/systemd-run/xdg-settings/hyprctl (fakes-launchers/) qui
# enregistrent la commande sans rien lancer, et de faux navigateurs dans un HOME de test.
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
source "$REPO/versions.env"
TESTS=$(dirname "$(readlink -f "$0")")
UP=$REPO/build/omarchy-${OMARCHY_TAG}
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }

H=$W/home-launch; B=$W/fake-browsers; rm -rf "$H" "$B"
mkdir -p "$H/.local/share/applications" "$B"
printf '#!/bin/sh\nexit 0\n' >"$B/fakechrome-stable"
printf '#!/bin/sh\n[ "$1" = --help ] && echo "  MOZ_LOG=…"\nexit 0\n' >"$B/fakefox"
chmod 755 "$B"/*
# Entrée locale du type de celle de Mint (firejail + options + %U), et autres formes.
cat >"$H/.local/share/applications/fakechrome.desktop" <<EOD
[Desktop Entry]
Name=Fake Chrome
Exec=firejail  --noprofile $B/fakechrome-stable --enable-features=VaapiVideoDecodeLinuxGL,VaapiVideoEncoder --use-angle=gl %U
[Desktop Action new-window]
Exec=$B/fakechrome-stable --action
EOD
# omarchy-launch-webapp n'accepte que les navigateurs de type Chromium (google-chrome*…).
cp "$H/.local/share/applications/fakechrome.desktop" "$H/.local/share/applications/google-chrome-test.desktop"
printf '[Desktop Entry]\nName=Fake Fox\nExec=%s %%u\n' "$B/fakefox" >"$H/.local/share/applications/fakefox.desktop"
printf '[Desktop Entry]\nName=Quoted\nExec="%s" --title="Mon navigateur" --rate=100%%%% %%F\n' "$B/fakechrome-stable" >"$H/.local/share/applications/quoted.desktop"

LOG=$W/launch.log
run() { # $1 navigateur par défaut ; $2 script ; $3… arguments → commande enregistrée
  : >"$LOG"
  env -i HOME="$H" PATH="$TESTS/fakes-launchers:$REPO/overlay/bin:$UP/bin:/usr/bin:/bin" OMM_LAUNCH_LOG="$LOG" \
    OMM_FAKE_BROWSER="$1" HYPRLAND_INSTANCE_SIGNATURE=test "${@:2}" >/dev/null 2>&1
  sleep 0.2  # setsid peut rendre la main avant l'écriture
  cat "$LOG"
}
chrome_cmd="firejail
--noprofile
$B/fakechrome-stable
--enable-features=VaapiVideoDecodeLinuxGL,VaapiVideoEncoder
--use-angle=gl"

echo "== Lanceurs d'applications (couche Mint)"
ck "1. upstream (reproduction) : entrée firejail → « firejail » seul, pas de navigateur" \
  "[[ \$(run fakechrome.desktop $UP/bin/omarchy-launch-browser) == \$'firejail\n----' ]]"
ck "2. navigateur (SUPER+SHIFT+Entrée) : commande Exec= complète, sans %U" \
  "[[ \$(run fakechrome.desktop omarchy-launch-browser) == \"\$chrome_cmd\"\$'\n----' ]]"
ck "3. navigateur privé + URL : --incognito et URL ajoutés ; focus sur fakechrome" \
  "[[ \$(run fakechrome.desktop omarchy-launch-browser --private https://exemple.org) == \"\$chrome_cmd\"\$'\n--incognito\nhttps://exemple.org\n----\nfocus ^fakechrome.*\$' ]]"
ck "4. navigateur de type Firefox : --private-window (détection sur le vrai programme)" \
  "[[ \$(run fakefox.desktop omarchy-launch-browser --private) == \"$B/fakefox\"\$'\n--private-window\n----' ]]"
ck "5. application web : commande Exec= complète + --app=URL" \
  "[[ \$(run google-chrome-test.desktop omarchy-launch-webapp https://chatgpt.com) == \"\$chrome_cmd\"\$'\n--app=https://chatgpt.com\n----' ]]"
ck "6. upstream (reproduction) : application web → « firejail --app=… »" \
  "[[ \$(run google-chrome-test.desktop $UP/bin/omarchy-launch-webapp https://chatgpt.com) == \$'firejail\n--app=https://chatgpt.com\n----' ]]"
ck "7. Exec= avec guillemets, %% et %F (spécification Desktop Entry)" \
  "[[ \$(run quoted.desktop omarchy-launch-browser) == \"$B/fakechrome-stable\"\$'\n--title=Mon navigateur\n--rate=100%\n----' ]]"
ck "8. entrée introuvable : échec sans rien lancer" "[[ -z \$(run absent.desktop omarchy-launch-browser) ]]"
ck "9. gestionnaire de fichiers (SUPER+SHIFT+F) : Nemo" "[[ \$(run x omarchy-launch-nautilus) == \$'nemo\n----' ]]"
ck "10. gestionnaire de fichiers au dossier du terminal : Nemo + dossier" \
  "[[ \$(run x omarchy-launch-nautilus-cwd) == \$'nemo\n/tmp/dossier-du-terminal\n----' ]]"
ck "11. calculatrice (SUPER+CTRL+Q, XF86Calculator → omacalc) : GNOME Calculator" "[[ \$(run x omacalc) == \$'gnome-calculator\n----' ]]"
ck "12. Omawrite (SUPER+SHIFT+W) : Xed" "[[ \$(run x omawrite) == \$'xed\n----' ]]"
if [[ -x /usr/bin/spotify ]]; then
  ck "13. musique (SUPER+SHIFT+M) : Spotify installé → Spotify (comportement d'origine)" "[[ \$(run x omarchy-launch-spotify) == \$'/usr/bin/spotify\n----' ]]"
else
  ck "13. musique (SUPER+SHIFT+M), Spotify absent : Rhythmbox (et non l'installateur Arch)" "[[ \$(run x omarchy-launch-spotify) == \$'rhythmbox\n----' ]]"
fi
ck "14. équivalents Mint installés : nemo, gnome-calculator, xed, rhythmbox" "command -v nemo gnome-calculator xed rhythmbox >/dev/null"
ck "15. hors session Omarchy (PATH standard : Cinnamon) : aucun de ces lanceurs visible" \
  "! env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin sh -c 'command -v omacalc || command -v omawrite || command -v omarchy-launch-browser || command -v omarchy-mint-desktop-exec'"

echo; echo "RÉSULTAT lanceurs : $pass PASS, $failc FAIL"
exit $((failc > 0))
