#!/bin/bash
# Sélecteur LightDM (5k) : VRAIS install.sh --step session et uninstall.sh, exécutés en
# root FICTIF (unshare -r) en mode simulation (OMM_SIM_ROOT) : racine système et base dpkg
# de test, copiées des vraies (entrées de /usr/share/{xsessions,wayland-sessions}, paquets
# hyprland et cinnamon-common). Mise à jour du paquet hyprland simulée par fakeroot dpkg -i
# d'un faux paquet dans la racine de test. Le vrai système n'est jamais écrit (vérifié).
# Appelé par tests/session/run.sh ($OMM_TEST_WORK, $OMM_TEST_REPO).
W=${OMM_TEST_WORK:?}; REPO=${OMM_TEST_REPO:?}
source "$REPO/versions.env"
pass=0; failc=0
ck() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass + 1)); else echo "  FAIL  $1"; failc=$((failc + 1)); fi; }
SRC=$REPO/system/wayland-sessions/hyprland-omarchy.desktop
TESTS=$(dirname "$(readlink -f "$0")")
ME=$(id -un); ME_UID=$(id -u)
WS=/usr/share/wayland-sessions

hash_tree() { (cd "$1" && find . \( -type f -o -type l \) -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum; find . -printf '%p %m\n' | LC_ALL=C sort) | sha256sum; }
real_state() { { ls -la /usr/share/wayland-sessions /usr/share/xsessions; LC_ALL=C dpkg-divert --list | LC_ALL=C sort; } | sha256sum; }
hypr_state() { [[ -d $HOME/.config/hypr ]] || { echo absent; return; }; (cd "$HOME/.config/hypr" && find . -printf '%p %s %T@ %m\n' | LC_ALL=C sort) | sha256sum; }

# Racine de simulation : copie des entrées réelles, base dpkg minimale (statut et listes
# des deux paquets propriétaires).
mksim() { # $1 dossier
  local S=$1
  rm -rf "$S"; mkdir -p "$S/sysroot/usr/share/xsessions" "$S/sysroot$WS" "$S/dpkg/info" "$S/dpkg/updates" "$S/dpkg/triggers" "$S/state"
  cp -p /usr/share/xsessions/*.desktop "$S/sysroot/usr/share/xsessions/"
  # État d'origine des paquets, même si l'étape session a été appliquée sur la machine :
  # entrée Omarchy exclue, entrées Hyprland reprises sous leur nom d'origine si détournées.
  local f e p
  for f in "$WS"/*.desktop; do [[ $f == "$LIGHTDM_SESSION_FILE" ]] || cp -p "$f" "$S/sysroot$WS/"; done
  for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do
    p=${e%%|*}
    [[ -f $p ]] || cp -p "$p$LIGHTDM_DIVERT_SUFFIX" "$S/sysroot$p"
  done
  for p in hyprland cinnamon-common; do
    dpkg-query -s "$p" | awk '/^Conffiles:/{c=1; next} c && /^ /{next} {c=0; print}'; echo
    cp /var/lib/dpkg/info/$p.list "$S/dpkg/info/"
  done >"$S/dpkg/status"
  : >"$S/dpkg/diversions"
  # Faux AccountsService : utilisateur appelant (XSession neutre par défaut) et root.
  mkdir -p "$S/accounts/User$ME_UID" "$S/accounts/User0"
  printf cinnamon >"$S/accounts/User$ME_UID/XSession"
  printf hyprland-uwsm >"$S/accounts/User0/XSession"
  for k in Session:"" SessionType:wayland Language:fr_FR.UTF-8 Email:test@invalid IconFile:/var/lib/AccountsService/icons/test; do
    printf '%s' "${k#*:}" >"$S/accounts/User$ME_UID/${k%%:*}"
  done
  : >"$S/accounts/calls"
}
# Root fictif lancé « via sudo » par l'utilisateur réel (SUDO_USER), faux AccountsService.
sim() { OMM_SIM_ROOT=$1 OMM_SIM_BUSCTL=$TESTS/fakes-accounts/busctl OMM_FAKE_ACCOUNTS=$1/accounts SUDO_USER=$ME unshare -r "${@:2}"; }
visible() { (OMM_SIM_ROOT=$1; source "$REPO/lib/lightdm-sessions.sh"; ses_visible); }
expected=$(printf '%s\n' "${LIGHTDM_EXPECTED_SESSIONS[@]}" | LC_ALL=C sort)

real0=$(real_state); hypr0=$(hypr_state)
as_real0=$(busctl --system get-property org.freedesktop.Accounts /org/freedesktop/Accounts/User$ME_UID org.freedesktop.Accounts.User XSession 2>/dev/null)
S=$W/lightdm-sim; mksim "$S"
orig=$(hash_tree "$S/sysroot")
declare -A pkgsha
for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do p=${e%%|*}; pkgsha[$p]=$(sha256sum <"$S/sysroot$p"); done

echo "== Sélecteur LightDM : une seule session Hyprland"
ck "1. état initial (copie du réel) : « Hyprland » et « Hyprland (uwsm-managed) » proposées" \
  "visible $S | grep -qx 'Hyprland' && visible $S | grep -qx 'Hyprland (uwsm-managed)'"
ck "2. propriétaire dpkg réel des deux entrées : paquet hyprland (lignes de détournement ignorées)" \
  "[[ \$(LC_ALL=C dpkg -S $WS/hyprland.desktop $WS/hyprland-uwsm.desktop 2>/dev/null | grep -v diversion | cut -d: -f1 | sort -u) == hyprland ]]"
sim "$S" "$REPO/install.sh" --step session >"$W/lightdm-install1.log" 2>&1; rc1=$?
ck "3. install.sh --step session (root fictif) : succès" "((rc1 == 0))"
ck "4. sessions proposées = Cinnamon ×3 + Hyprland (Omarchy), rien d'autre" "[[ \$(visible $S) == \"\$expected\" ]]"
ck "5. une seule session Hyprland : Hyprland (Omarchy)" "[[ \$(visible $S | grep -c '^Hyprland') == 1 ]] && visible $S | grep -qx 'Hyprland (Omarchy)'"
ck "6. aucune session « Hyprland » générique" "! visible $S | grep -qx 'Hyprland'"
ck "7. aucune session « Hyprland (uwsm-managed) »" "! visible $S | grep -qx 'Hyprland (uwsm-managed)'"
f=$S/sysroot$LIGHTDM_SESSION_FILE
ck "8. entrée installée : Exec=/opt/omarchy/libexec/omarchy-mint-session, identique au dépôt, 644" \
  "cmp -s $SRC $f && grep -qx 'Exec=/opt/omarchy/libexec/omarchy-mint-session' $f && grep -qx 'Name=Hyprland (Omarchy)' $f && [[ \$(stat -c %a $f) == 644 ]]"
ok9=1
for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do p=${e%%|*}
  [[ ! -e $S/sysroot$p && $(sha256sum <"$S/sysroot$p$LIGHTDM_DIVERT_SUFFIX") == "${pkgsha[$p]}" ]] || ok9=0
  [[ $(LC_ALL=C dpkg-divert --admindir "$S/dpkg" --listpackage "$p") == LOCAL ]] || ok9=0
done
ck "9. fichiers du paquet conservés intacts sous le nom détourné ; détournements dpkg LOCAL enregistrés" "((ok9))"
ck "10. journal : 1 sessionfile + 2 divert, rien d'autre" \
  "[[ \$(cut -f1 $S/state/system-changes.tsv | sort | uniq -c | awk '{print \$2\":\"\$1}' | paste -sd' ') == 'divert:2 sessionfile:1' ]]"
t1=$(hash_tree "$S/sysroot"); d1=$(sha256sum <"$S/dpkg/diversions"); j1=$(sha256sum <"$S/state/system-changes.tsv")
sim "$S" "$REPO/install.sh" --step session >"$W/lightdm-install2.log" 2>&1; rc2=$?
ck "11. idempotence : second passage sans changement (arbre, détournements, journal)" \
  "((rc2 == 0)) && [[ \$(hash_tree $S/sysroot) == '$t1' && \$(sha256sum <$S/dpkg/diversions) == '$d1' && \$(sha256sum <$S/state/system-changes.tsv) == '$j1' ]] && grep -q 'déjà masqué' $W/lightdm-install2.log"
ck "12. install.sh --list : étape session « fait »" "OMM_SIM_ROOT=$S $REPO/install.sh --list 2>/dev/null | grep -E '^  session ' | grep -q fait"

# Mise à jour du paquet hyprland (faux paquet 99.0-test) dans une copie de la racine.
U=$W/lightdm-upgrade; rm -rf "$U"; cp -a "$S" "$U"; P=$W/lightdm-pkg; rm -rf "$P"
mkdir -p "$P/DEBIAN" "$P$WS"
for n in hyprland hyprland-uwsm; do printf '[Desktop Entry]\nName=MAJ %s\nExec=true\nType=Application\n' "$n" >"$P$WS/$n.desktop"; done
printf 'Package: hyprland\nVersion: 99.0-test\nArchitecture: amd64\nMaintainer: test <test@invalid>\nDescription: faux paquet de test\n' >"$P/DEBIAN/control"
dpkg-deb --root-owner-group -b "$P" "$W/hyprland-test.deb" >/dev/null
fakeroot dpkg --admindir "$U/dpkg" --instdir "$U/sysroot" --force-not-root --force-script-chrootless \
  --force-depends --log=/dev/null -i "$W/hyprland-test.deb" >"$W/lightdm-upgrade.log" 2>&1; rcu=$?
ck "13. mise à jour du paquet hyprland : fichiers écrits sous le nom détourné, sélecteur inchangé" \
  "((rcu == 0)) && grep -q 'MAJ hyprland' $U/sysroot$WS/hyprland.desktop$LIGHTDM_DIVERT_SUFFIX && [[ \$(visible $U) == \"\$expected\" ]]"

# Refus sans écriture : entrée inattendue, fichier Omarchy étranger, détournement étranger.
R=$W/lightdm-refus
mksim "$R"; sed -i 's/^Name=Hyprland$/Name=Autre/' "$R/sysroot$WS/hyprland.desktop"; r0=$(hash_tree "$R/sysroot")
sim "$R" "$REPO/install.sh" --step session >/dev/null 2>&1; ra=$?
ok14=$(( ra != 0 )); [[ $(hash_tree "$R/sysroot") == "$r0" && ! -s $R/dpkg/diversions && ! -s $R/state/system-changes.tsv ]] || ok14=0
mksim "$R"; printf '[Desktop Entry]\nName=Hyprland (Omarchy)\nExec=autre\n' >"$R/sysroot$LIGHTDM_SESSION_FILE"; r0=$(hash_tree "$R/sysroot")
sim "$R" "$REPO/install.sh" --step session >/dev/null 2>&1; rb=$?
(( rb != 0 )) && [[ $(hash_tree "$R/sysroot") == "$r0" && ! -s $R/dpkg/diversions ]] || ok14=0
mksim "$R"; LC_ALL=C dpkg-divert --admindir "$R/dpkg" --instdir "$R/sysroot" --local --rename --divert "$WS/hyprland.desktop.autre" --add "$WS/hyprland.desktop" >/dev/null 2>&1
r0=$(hash_tree "$R/sysroot"); rd0=$(sha256sum <"$R/dpkg/diversions")
sim "$R" "$REPO/install.sh" --step session >/dev/null 2>&1; rc=$?
(( rc != 0 )) && [[ $(hash_tree "$R/sysroot") == "$r0" && $(sha256sum <"$R/dpkg/diversions") == "$rd0" ]] || ok14=0
ck "14. refus SANS écriture : Name= inattendu, entrée Omarchy étrangère, détournement étranger" "((ok14))"

# Désinstallation ciblée, puis complète (nouvelle racine) avec un détournement étranger préexistant.
sim "$S" "$REPO/uninstall.sh" --step session --apply >"$W/lightdm-uninstall1.log" 2>&1; ru=$?
ck "15. uninstall.sh --step session : racine revenue à l'identique (noms, contenus, droits), aucun détournement, journal vidé" \
  "((ru == 0)) && [[ \$(hash_tree $S/sysroot) == '$orig' && ! -s $S/dpkg/diversions ]] && ! grep -qE '^(sessionfile|divert)' $S/state/system-changes.tsv"
F=$W/lightdm-full; mksim "$F"; mkdir -p "$F/sysroot/usr/share/doc/tiers"; echo tiers >"$F/sysroot/usr/share/doc/tiers/f"
LC_ALL=C dpkg-divert --admindir "$F/dpkg" --instdir "$F/sysroot" --local --rename --divert /usr/share/doc/tiers/f.tiers --add /usr/share/doc/tiers/f >/dev/null 2>&1
f0=$(hash_tree "$F/sysroot"); fd0=$(sha256sum <"$F/dpkg/diversions")
sim "$F" "$REPO/install.sh" --step session >/dev/null 2>&1 && sim "$F" "$REPO/uninstall.sh" --apply >"$W/lightdm-uninstall2.log" 2>&1; rf=$?
ck "16. uninstall.sh --apply (complet) : ne retire que les éléments d'omarchy-mint (détournement tiers conservé, racine identique)" \
  "((rf == 0)) && [[ \$(hash_tree $F/sysroot) == '$f0' && \$(sha256sum <$F/dpkg/diversions) == '$fd0' ]]"

# ~/.dmrc (dernière session mémorisée) : HOME de test $OMM_SIM_ROOT/home.
dmrc_real0=$(sha256sum <"$HOME/.dmrc" 2>/dev/null)
dsim() { # $1 dossier ; $2 contenu de ~/.dmrc (vide = pas de fichier) ; $3 droits
  mksim "$1"; mkdir -p "$1/home"
  [[ -z $2 ]] || { printf '%s' "$2" >"$1/home/.dmrc"; chmod "${3:-644}" "$1/home/.dmrc"; }
}
D=$W/lightdm-dmrc
orig_dmrc=$'[Desktop]\nSession=hyprland-uwsm\nLanguage=fr_FR.UTF-8\n'
dsim "$D" "$orig_dmrc" 600; d0=$(sha256sum <"$D/home/.dmrc")
sim "$D" "$REPO/install.sh" --step session >"$W/lightdm-dmrc1.log" 2>&1; rd1=$?
ck "19. ~/.dmrc « Session=hyprland-uwsm » : seule cette ligne devient « Session=hyprland-omarchy » (autres lignes, droits 600 conservés)" \
  "((rd1 == 0)) && [[ \$(cat $D/home/.dmrc) == \$'[Desktop]\nSession=hyprland-omarchy\nLanguage=fr_FR.UTF-8' && \$(stat -c %a $D/home/.dmrc) == 600 ]] && [[ \$(diff <(printf '%s' \"\$orig_dmrc\") $D/home/.dmrc | grep -c '^[<>]') == 2 ]]"
ck "20. journal : une ligne dmrc (empreinte après migration | sauvegarde identique à l'original)" \
  "[[ \$(grep -c '^dmrc' $D/state/system-changes.tsv) == 1 ]] && b=\$(awk -F'\t' '\$1==\"dmrc\"{split(\$3,a,\"|\"); print a[2]}' $D/state/system-changes.tsv) && [[ \$(sha256sum <\"\$b\") == '$d0' ]]"
m1=$(sha256sum <"$D/home/.dmrc"); j1=$(sha256sum <"$D/state/system-changes.tsv")
sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1
ck "21. idempotence : second passage, ~/.dmrc et journal inchangés" \
  "[[ \$(sha256sum <$D/home/.dmrc) == '$m1' && \$(sha256sum <$D/state/system-changes.tsv) == '$j1' ]]"
sim "$D" "$REPO/uninstall.sh" --step session --apply >"$W/lightdm-dmrc-u1.log" 2>&1
ck "22. uninstall --step session : ~/.dmrc restauré à l'identique (contenu, droits), sessions rétablies" \
  "[[ \$(sha256sum <$D/home/.dmrc) == '$d0' && \$(stat -c %a $D/home/.dmrc) == 600 ]] && visible $D | grep -qx 'Hyprland (uwsm-managed)' && ! grep -q '^dmrc' $D/state/system-changes.tsv"
dsim "$D" "$orig_dmrc"
sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1
printf '[Desktop]\nSession=cinnamon\nLanguage=fr_FR.UTF-8\n' >"$D/home/.dmrc"; u0=$(sha256sum <"$D/home/.dmrc")
sim "$D" "$REPO/uninstall.sh" --step session --apply >"$W/lightdm-dmrc-u2.log" 2>&1
ck "23. ~/.dmrc modifié après l'installation (Session=cinnamon) : NON écrasé par uninstall (signalé)" \
  "[[ \$(sha256sum <$D/home/.dmrc) == '$u0' ]] && grep -q 'modifié depuis' $W/lightdm-dmrc-u2.log"
dsim "$D" "$orig_dmrc"
sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1 && sim "$D" "$REPO/uninstall.sh" --apply >"$W/lightdm-dmrc-u3.log" 2>&1
ck "24. uninstall --apply (complet) : ~/.dmrc restauré à l'identique" "[[ \$(cat $D/home/.dmrc) == \"\${orig_dmrc%$'\n'}\" && \$(sha256sum <$D/home/.dmrc) == \$(printf '%s' \"\$orig_dmrc\" | sha256sum) ]]"
ok25=1
for c in $'[Desktop]\nSession=cinnamon\n' $'[Desktop]\nSession=hyprland-uwsm \n' $'[Desktop]\nSession=hyprland-uwsm\nSession=cinnamon\n' $'[Autre]\nSession=hyprland-uwsm\n' $'[Desktop]\r\nSession=hyprland-uwsm\r\n'; do
  dsim "$D" "$c"; c0=$(sha256sum <"$D/home/.dmrc")
  sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1 || ok25=0
  [[ $(sha256sum <"$D/home/.dmrc") == "$c0" ]] && ! grep -q '^dmrc' "$D/state/system-changes.tsv" || ok25=0
done
ck "25. autre valeur (cinnamon, espace final, deux Session=, autre section, CRLF) : ~/.dmrc inchangé, rien journalisé" "((ok25))"
dsim "$D" ""; sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1; rd6=$?
ck "26. ~/.dmrc absent : étape réussie, aucun ~/.dmrc créé" "((rd6 == 0)) && [[ ! -e $D/home/.dmrc ]] && ! grep -q '^dmrc' $D/state/system-changes.tsv"
dsim "$D" ""; printf '%s' "$orig_dmrc" >"$D/home/dmrc-cible"; ln -s dmrc-cible "$D/home/.dmrc"
sim "$D" "$REPO/install.sh" --step session >/dev/null 2>&1
ck "27. ~/.dmrc lien symbolique : ni suivi ni modifié" "[[ -L $D/home/.dmrc && \$(cat $D/home/dmrc-cible) == \"\${orig_dmrc%$'\n'}\" ]] && ! grep -q '^dmrc' $D/state/system-changes.tsv"
ck "28. vrai ~/.dmrc non modifié" "[[ \$(sha256sum <\"\$HOME/.dmrc\" 2>/dev/null) == '$dmrc_real0' ]]"

# AccountsService (faux service D-Bus du test) : XSession de l'utilisateur appelant.
xs() { cat "$1/accounts/User${2:-$ME_UID}/XSession"; }
others() { (cd "$1/accounts" && for f in User$ME_UID/* User0/*; do [[ ${f##*/} == XSession ]] || printf '%s=%s\n' "$f" "$(cat "$f")"; done) | sha256sum; }
asim() { mksim "$1"; mkdir -p "$1/home"; printf '%s' "$2" >"$1/accounts/User$ME_UID/XSession"; }
A=$W/lightdm-as
asim "$A" hyprland-uwsm; o0=$(others "$A")
sim "$A" "$REPO/install.sh" --step session >"$W/lightdm-as1.log" 2>&1; ra=$?
ck "A. XSession=hyprland-uwsm → hyprland-omarchy (SetXSession, utilisateur appelant)" "((ra == 0)) && [[ \$(xs $A) == hyprland-omarchy ]] && grep -q 'SetXSession s hyprland-omarchy' $A/accounts/calls"
ck "A'. journal : accountsservice uid ; utilisateur|ancienne|nouvelle|objet" \
  "grep -qxF \$'accountsservice\t$ME_UID\t$ME|hyprland-uwsm|hyprland-omarchy|/org/freedesktop/Accounts/User$ME_UID' $A/state/system-changes.tsv"
ck "G. aucune autre propriété modifiée (Session, SessionType, Language, Email, IconFile ; root) ; seuls FindUserById, XSession, SetXSession appelés" \
  "[[ \$(others $A) == '$o0' ]] && ! grep -vE '^--system (call org.freedesktop.Accounts /org/freedesktop/Accounts org.freedesktop.Accounts FindUserById x [0-9]+|get-property org.freedesktop.Accounts /org/freedesktop/Accounts/User[0-9]+ org.freedesktop.Accounts.User XSession|call org.freedesktop.Accounts /org/freedesktop/Accounts/User[0-9]+ org.freedesktop.Accounts.User SetXSession s [a-z-]+)$' $A/accounts/calls"
ck "I. lancé via sudo (SUDO_USER=$ME) : vise User$ME_UID, jamais root (User0 inchangé, jamais appelé)" \
  "[[ \$(xs $A 0) == hyprland-uwsm ]] && ! grep -q 'User0\\b\\|FindUserById x 0\$' $A/accounts/calls"
c1=$(wc -l <"$A/accounts/calls"); j1=$(sha256sum <"$A/state/system-changes.tsv"); t1=$(hash_tree "$A/sysroot")
sim "$A" "$REPO/install.sh" --step session >"$W/lightdm-as2.log" 2>&1; rj=$?
ck "J. idempotence : second passage sans SetXSession, journal et racine inchangés" \
  "((rj == 0)) && ! tail -n +\$((c1 + 1)) $A/accounts/calls | grep -q SetXSession && [[ \$(sha256sum <$A/state/system-changes.tsv) == '$j1' && \$(hash_tree $A/sysroot) == '$t1' ]] && grep -q 'vaut déjà hyprland-omarchy' $W/lightdm-as2.log"
sim "$A" "$REPO/uninstall.sh" --step session --apply >"$W/lightdm-as-u1.log" 2>&1
ck "E. désinstallation après migration : XSession restaurée à hyprland-uwsm ; autres propriétés intactes" \
  "[[ \$(xs $A) == hyprland-uwsm && \$(others $A) == '$o0' ]] && ! grep -q '^accountsservice' $A/state/system-changes.tsv"
asim "$A" hyprland-uwsm; sim "$A" "$REPO/install.sh" --step session >/dev/null 2>&1
printf cinnamon >"$A/accounts/User$ME_UID/XSession"
sim "$A" "$REPO/uninstall.sh" --step session --apply >"$W/lightdm-as-u2.log" 2>&1
ck "F. XSession changée après l'installation (cinnamon) : NON restaurée, conflit signalé" \
  "[[ \$(xs $A) == cinnamon ]] && grep -q 'CONFLIT AccountsService' $W/lightdm-as-u2.log"
asim "$A" hyprland-uwsm; sim "$A" "$REPO/install.sh" --step session >/dev/null 2>&1 && sim "$A" "$REPO/uninstall.sh" --apply >"$W/lightdm-as-u3.log" 2>&1
ck "E'. uninstall --apply (complet) : XSession restaurée à hyprland-uwsm" "[[ \$(xs $A) == hyprland-uwsm ]]"
okbcd=1
for v in hyprland-omarchy cinnamon ""; do
  asim "$A" "$v"; sim "$A" "$REPO/install.sh" --step session >/dev/null 2>&1 || okbcd=0
  [[ $(xs "$A") == "$v" ]] && ! grep -q SetXSession "$A/accounts/calls" && ! grep -q '^accountsservice' "$A/state/system-changes.tsv" || okbcd=0
done
ck "B/C/D. XSession déjà hyprland-omarchy, cinnamon, ou vide : aucun SetXSession, rien créé ni journalisé" "((okbcd))"
okh=1
for panne in unavailable fail-set; do
  asim "$A" hyprland-uwsm; printf '%s' "$orig_dmrc" >"$A/home/.dmrc"; : >"$A/accounts/$panne"
  h0=$(hash_tree "$A/sysroot"); hd0=$(sha256sum <"$A/home/.dmrc")
  sim "$A" "$REPO/install.sh" --step session >"$W/lightdm-as-$panne.log" 2>&1 && okh=0
  [[ $(hash_tree "$A/sysroot") == "$h0" && ! -s $A/dpkg/diversions && $(sha256sum <"$A/home/.dmrc") == "$hd0" && ! -s $A/state/system-changes.tsv && $(xs "$A") == hyprland-uwsm ]] || okh=0
done
ck "H. AccountsService indisponible ou SetXSession refusé : échec AVANT toute modification (sessions, détournements, ~/.dmrc, journal, XSession)" "((okh))"
oki=1
asim "$A" hyprland-uwsm; h0=$(hash_tree "$A/sysroot")
OMM_SIM_ROOT=$A OMM_SIM_BUSCTL=$TESTS/fakes-accounts/busctl OMM_FAKE_ACCOUNTS=$A/accounts env -u SUDO_USER -u PKEXEC_UID unshare -r "$REPO/install.sh" --step session >/dev/null 2>&1 && oki=0
OMM_SIM_ROOT=$A OMM_SIM_BUSCTL=$TESTS/fakes-accounts/busctl OMM_FAKE_ACCOUNTS=$A/accounts SUDO_USER=root unshare -r "$REPO/install.sh" --step session >/dev/null 2>&1 && oki=0
[[ $(hash_tree "$A/sysroot") == "$h0" && ! -s $A/dpkg/diversions && $(xs "$A") == hyprland-uwsm && $(xs "$A" 0) == hyprland-uwsm ]] || oki=0
ck "I'. root sans utilisateur appelant, ou SUDO_USER=root : refusé sans modification (root jamais visé)" "((oki))"
ck "vrai AccountsService non modifié (XSession lue par D-Bus)" \
  "[[ \$(busctl --system get-property org.freedesktop.Accounts /org/freedesktop/Accounts/User$ME_UID org.freedesktop.Accounts.User XSession 2>/dev/null) == '$as_real0' ]]"

ck "17. ~/.config/hypr inchangé ; jamais cité dans les journaux de test" \
  "[[ \$(hypr_state) == '$hypr0' ]] && ! grep -q '\.config/hypr/' $S/state/system-changes.tsv* $F/state/system-changes.tsv* 2>/dev/null"
ck "18. vrai système non modifié (/usr/share/{wayland-sessions,xsessions}, détournements dpkg)" "[[ \$(real_state) == '$real0' ]]"

echo; echo "RÉSULTAT sessions LightDM : $pass PASS, $failc FAIL"
exit $((failc > 0))
