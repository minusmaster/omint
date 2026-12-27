#!/bin/bash
# Terminal de la session Omarchy : xdg-terminal-exec (VRAI script épinglé v0.14.3) avec la
# liste config/xdg-terminal-exec/hyprland-xdg-terminals.list déployée dans un HOME de test
# qui reproduit celui de la machine (~/.config/xdg-terminals.list et
# X-Cinnamon-xdg-terminals.list → Velocitty). Uniquement --print-id (aucun terminal
# lancé ; option vérifiée dans le code : sortie avant toute exécution, sans cache).
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
source "$REPO/versions.env"
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }

XTE=/opt/omarchy/bin/xdg-terminal-exec
[[ -f $XTE && $(sha256sum <"$XTE" | cut -d' ' -f1) == "$XTE_SHA256" ]] || XTE=$REPO/build/xdg-terminal-exec-${XTE_TAG}/xdg-terminal-exec
[[ -f $XTE && $(sha256sum <"$XTE" | cut -d' ' -f1) == "$XTE_SHA256" ]] || { echo "ARRÊT : xdg-terminal-exec ${XTE_TAG} épinglé introuvable"; exit 1; }
for e in org.x.velocitty.desktop foot.desktop; do
  [[ -f /usr/share/applications/$e ]] || { echo "ARRÊT : /usr/share/applications/$e absent"; exit 1; }
done

H=$W/home-terminal; rm -rf "$H"; mkdir -p "$H/.config" "$H/.cache" "$H/.local/share"
printf 'org.x.velocitty.desktop\n' >"$H/.config/xdg-terminals.list"
printf 'org.x.velocitty.desktop\n' >"$H/.config/X-Cinnamon-xdg-terminals.list"
shared_sha=$(cat "$H/.config/xdg-terminals.list" "$H/.config/X-Cinnamon-xdg-terminals.list" | sha256sum)
xte() { # $1 = XDG_CURRENT_DESKTOP (vide = absent)
  env -i HOME=$H XDG_CACHE_HOME=$H/.cache XDG_DATA_HOME=$H/.local/share XDG_DATA_DIRS=/usr/share \
    PATH=/usr/bin:/bin ${1:+XDG_CURRENT_DESKTOP=$1} "$XTE" --print-id 2>/dev/null
}

echo "== Terminal : xdg-terminal-exec $XTE_TAG ($XTE)"
ck "1. avant correction, session Hyprland : Velocitty (reproduction du constat réel)" "[[ \$(xte Hyprland) == org.x.velocitty.desktop ]]"
install -m 0644 "$REPO/config/xdg-terminal-exec/hyprland-xdg-terminals.list" "$H/.config/hyprland-xdg-terminals.list"
ck "2. avec ~/.config/hyprland-xdg-terminals.list, session Hyprland (Omarchy) : foot" "[[ \$(xte Hyprland) == foot.desktop ]]"
ck "3. Cinnamon (X-Cinnamon) : toujours Velocitty" "[[ \$(xte X-Cinnamon) == org.x.velocitty.desktop ]]"
ck "4. sans bureau déclaré : toujours Velocitty (liste générique)" "[[ \$(xte '') == org.x.velocitty.desktop ]]"
ck "5. listes partagées (xdg-terminals.list, X-Cinnamon-…) inchangées" "[[ \$(cat $H/.config/xdg-terminals.list $H/.config/X-Cinnamon-xdg-terminals.list | sha256sum) == '$shared_sha' ]]"
ck "6. hors session Omarchy, xdg-terminal-exec n'est pas dans le PATH standard (Cinnamon, JaKooLit)" \
  "! env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin sh -c 'command -v xdg-terminal-exec' >/dev/null"

echo; echo "RÉSULTAT terminal : $pass PASS, $failc FAIL"
exit $((failc > 0))
