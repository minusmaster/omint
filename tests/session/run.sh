#!/bin/bash
# Tests de session omarchy-mint : lanceur overlay/libexec/omarchy-mint-session
# (92 contrôles, phase 4b-4) et rejeu du banc d'isolation 4b-2 (8 contrôles).
#
# Usage : tests/session/run.sh [--uwsm-deb FICHIER] [--keep] [--only launcher|isolation|real|polkit|terminal|deps|lightdm|launchers|lock|battery|update]
#
# Aucun effet sur le système réel :
# - un gestionnaire systemd --user ISOLÉ est lancé (SYSTEMD_UNIT_PATH limité à un
#   dossier temporaire, aucun générateur, XDG_RUNTIME_DIR temporaire) dans une
#   portée transitoire déléguée (systemd-run --user --scope -p Delegate=yes),
#   arrêtée et supprimée à la fin ;
# - toutes les unités sont des copies : cibles systemd de /usr/lib/systemd/user,
#   unités d'uwsm 0.26.4 (paquet .deb vérifié, jamais installé), démarrages XDG
#   produits par le vrai générateur, hypridle/swaync/waybar (tests/session/fixtures) ;
#   chaque ExecStart est remplacé par /bin/sleep infinity ;
# - faux uwsm, start-hyprland et logger (tests/session/fakes) ;
# - le lanceur est une copie dont seul le préfixe /opt/omarchy est remplacé.
# Rien n'est écrit hors du dossier temporaire ; aucun sudo.

set -uo pipefail

TESTS=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$TESTS/../..")
# shellcheck source=../../versions.env
. "$REPO/versions.env"
UWSM_DEB_NAME=uwsm_0.26.4-1ppa1_all.deb
UWSM_DEB_SHA256=ed1c3828915e5423df420edd56d389a892daf3bfcd2f26e412cc8645b496570b
UPSTREAM="$REPO/build/omarchy-${OMARCHY_TAG}"

uwsm_deb= keep=0 only=
while (($#)); do
  case $1 in
    --uwsm-deb) uwsm_deb=$2; shift 2 ;;
    --keep) keep=1; shift ;;
    --only) only=$2; shift 2 ;;
    *) echo "option inconnue : $1" >&2; exit 2 ;;
  esac
done

die() { echo "tests/session : $*" >&2; exit 2; }
[[ -d $UPSTREAM/.git && $(git -C "$UPSTREAM" rev-parse HEAD) == "$OMARCHY_COMMIT" ]] ||
  die "Omarchy ${OMARCHY_TAG} de référence absent : $UPSTREAM"
for cmd in systemd-run dpkg-deb /usr/lib/systemd/systemd /usr/lib/systemd/user-generators/systemd-xdg-autostart-generator; do
  command -v "$cmd" >/dev/null || [[ -x $cmd ]] || die "commande absente : $cmd"
done
systemctl --user show-environment >/dev/null 2>&1 || die "gestionnaire systemd utilisateur injoignable (session graphique requise)"

W=$(mktemp -d "${TMPDIR:-/tmp}/omm-session-test.XXXXXX")
scopes=()
finish() {
  local s
  for s in "${scopes[@]}"; do systemctl --user stop "$s" >/dev/null 2>&1; done
  if ((keep)); then echo "dossier conservé : $W"; else rm -rf -- "$W"; fi
}
trap finish EXIT

# --- uwsm : paquet vérifié, extrait (jamais installé) ---------------------------
if [[ -z $uwsm_deb ]]; then
  (cd "$W" && apt-get download "uwsm=0.26.4-1ppa1" >/dev/null 2>&1) || die "téléchargement d'uwsm impossible (utiliser --uwsm-deb)"
  uwsm_deb=$W/$UWSM_DEB_NAME
fi
[[ $(sha256sum <"$uwsm_deb" | cut -d' ' -f1) == "$UWSM_DEB_SHA256" ]] || die "SHA-256 inattendu : $uwsm_deb"
dpkg-deb -x "$uwsm_deb" "$W/uwsm"
UX=$W/uwsm/usr/lib/systemd/user

# --- Unités de test ----------------------------------------------------------------
U=$W/units
mkdir -p "$U/xdg-desktop-autostart.target.wants" "$U/graphical-session.target.wants"
for f in graphical-session.target graphical-session-pre.target xdg-desktop-autostart.target app.slice session.slice background.slice; do
  cp "/usr/lib/systemd/user/$f" "$U/"
done
for f in wayland-session@.target wayland-session-xdg-autostart@.target wayland-session-shutdown.target \
  wayland-session-pre@.target wayland-session-envelope@.target app-graphical.slice session-graphical.slice background-graphical.slice; do
  cp "$UX/$f" "$U/"
done
sed -e 's#^ExecStart=.*#ExecStart=/bin/sleep infinity#' -e 's#^Type=notify#Type=simple#' \
  -e '/^NotifyAccess/d' -e '/^EnvironmentFile/d' "$UX/wayland-wm@.service" >"$U/wayland-wm@.service"
printf '[Unit]\nDescription=bouchon wayland-wm-env\n[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/bin/true\n' >"$U/wayland-wm-env@.service"
printf '[Unit]\nDescription=bouchon waitenv\n[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/bin/true\n' >"$U/wayland-session-waitenv.service"
for t in idle basic shutdown; do
  printf '[Unit]\nDescription=bouchon %s\nDefaultDependencies=no\n' "$t" >"$U/$t.target"
done
printf '[Unit]\nDescription=simulation docker-desktop (Requires=graphical-session.target)\nRequires=graphical-session.target\nAfter=graphical-session.target\n[Service]\nType=exec\nExecStart=/bin/sleep infinity\n' >"$U/docker-sim.service"

# Démarrages XDG : vrai générateur (lecture seule des .desktop), ExecStart neutralisé,
# ExecCondition conservé.
mkdir -p "$W/gen/n" "$W/gen/e" "$W/gen/l"
env -i HOME="$HOME" XDG_CURRENT_DESKTOP=Hyprland PATH=/usr/bin:/bin \
  /usr/lib/systemd/user-generators/systemd-xdg-autostart-generator "$W/gen/n" "$W/gen/e" "$W/gen/l" 2>/dev/null
expected=0
for f in "$W"/gen/l/app-*@autostart.service; do
  [[ -e $f ]] || continue
  b=$(basename "$f")
  sed 's#^ExecStart=.*#ExecStart=/bin/sleep infinity#' "$f" >"$U/$b"
  [[ -L $W/gen/l/xdg-desktop-autostart.target.wants/$b ]] || continue
  ln -s "../$b" "$U/xdg-desktop-autostart.target.wants/$b"
  ok=1
  while IFS= read -r cond; do
    bin=${cond%% *}
    if [[ ! -x $bin ]] || ! eval "env -i XDG_CURRENT_DESKTOP=Hyprland $cond" >/dev/null 2>&1; then ok=0; fi
  done < <(sed -n 's/^ExecCondition=//p' "$f")
  ((ok)) && expected=$((expected + 1))
done
echo "$expected" >"$W/expected-apps"

for u in hypridle swaync waybar; do
  sed -e '/^#/d' -e 's#^ExecStart=.*#ExecStart=/bin/sleep infinity#' -e 's#^Type=dbus#Type=simple#' \
    -e '/^BusName/d' -e '/^ExecReload/d' "$TESTS/fixtures/$u.service" >"$U/$u.service"
  ln -s "../$u.service" "$U/graphical-session.target.wants/$u.service"
done

# Variante 4b-2 : compléments de test (le lanceur, lui, crée les siens à l'exécution).
cp -a "$U" "$W/units-4b2"
for u in hypridle swaync waybar; do
  mkdir -p "$W/units-4b2/$u.service.d"
  printf '[Unit]\nConditionEnvironment=!OMARCHY_MINT_SESSION\n' >"$W/units-4b2/$u.service.d/omarchy-mint.conf"
done

# --- Préfixe, lanceur à préfixe substitué, HOME fictif ---------------------------------
mkdir -p "$W/prefix/upstream" "$W/prefix/libexec" "$W/home/.config"
ln -s "$UPSTREAM" "$W/prefix/upstream/${OMARCHY_TAG}"
ln -s "$REPO/overlay/bin" "$W/prefix/bin"
# Deux préfixes : « prefix » (faux uwsm : le lanceur de compositeur appelle le FAUX
# start-hyprland) et « prefix-real » (vrai uwsm : il appelle le VRAI /usr/bin/start-hyprland).
mkdir -p "$W/prefix-real/upstream" "$W/prefix-real/libexec"
ln -s "$UPSTREAM" "$W/prefix-real/upstream/${OMARCHY_TAG}"
ln -s "$REPO/overlay/bin" "$W/prefix-real/bin"
for f in "$REPO"/overlay/libexec/*; do
  n=$(basename "$f")
  sed -e "s#/opt/omarchy#$W/prefix#g" -e "s#/usr/bin/start-hyprland#$TESTS/fakes/start-hyprland#g" "$f" >"$W/prefix/libexec/$n"
  sed "s#/opt/omarchy#$W/prefix-real#g" "$f" >"$W/prefix-real/libexec/$n"
  [[ -x $f ]] && chmod +x "$W/prefix/libexec/$n" "$W/prefix-real/libexec/$n"
done
# Garde de veille : remplacé par un faux dans les deux préfixes (le vrai prendrait un verrou
# d'inhibition réel auprès de logind) ; testé à part (test-lock.sh, moniteur simulé).
for pfx in prefix prefix-real; do
  install -m 0755 "$TESTS/fakes/omarchy-mint-sleep-lock-guard" "$W/$pfx/libexec/omarchy-mint-sleep-lock-guard"
done
cp -r "$REPO/config/hypr-omarchy" "$W/home/.config/"

# Unités pour la chaîne réelle : vraies unités d'uwsm installé (ExecStart = /usr/bin/uwsm).
UR=$W/units-real
mkdir -p "$UR/graphical-session.target.wants"
for f in graphical-session.target graphical-session-pre.target xdg-desktop-autostart.target \
  app.slice session.slice background.slice app-graphical.slice background-graphical.slice session-graphical.slice \
  wayland-session-bindpid@.service wayland-session-envelope@.target wayland-session-pre@.target \
  wayland-session-shutdown.target wayland-session@.target wayland-session-waitenv.service \
  wayland-session-xdg-autostart@.target wayland-wm-app-daemon.service wayland-wm-env@.service wayland-wm@.service; do
  cp "/usr/lib/systemd/user/$f" "$UR/" || die "unité uwsm absente : $f (uwsm installé ?)"
done
for t in basic shutdown; do cp "$U/$t.target" "$UR/"; done
# Bus de session privé, activé comme le vrai (dbus-user-session) mais sans activation de services.
cp "$TESTS/fixtures/test-bus.conf" "$UR/test-bus.conf"
printf '[Unit]\nDescription=bus D-Bus privé (test)\n[Socket]\nListenStream=%%t/bus\n' >"$UR/dbus.socket"
printf '[Unit]\nDescription=bus D-Bus privé (test)\nRequires=dbus.socket\n[Service]\nExecStart=/usr/bin/dbus-daemon --config-file=%s --nofork --nopidfile\n' "$UR/test-bus.conf" >"$UR/dbus.service"
printf '[Unit]\nDescription=repos (test)\nDefaultDependencies=no\nWants=dbus.socket\n' >"$UR/idle.target"
for u in hypridle swaync waybar; do
  cp "$U/$u.service" "$UR/"; ln -s "../$u.service" "$UR/graphical-session.target.wants/$u.service"
done

start_nested() { # $1 unités ; $2 dossier run ; $3 nom de portée ; $4 script (nested.sh par défaut)
  systemd-run --user --scope -p Delegate=yes --unit="$3" --collect \
    "$TESTS/${4:-nested.sh}" "$1" "$2" >"$W/$3.log" 2>&1 &
  scopes+=("$3.scope")
  local i
  for i in $(seq 50); do
    if [[ $(env -i PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$2/rt" systemctl --user is-system-running 2>/dev/null) == running ]]; then
      [[ ${4:-} != nested-bus.sh ]] && return 0
      # bus privé : attendre que systemd y soit inscrit
      env -i PATH=/usr/bin:/bin busctl --address="unix:path=$2/rt/bus" status org.freedesktop.systemd1 >/dev/null 2>&1 && return 0
    fi
    sleep 0.2
  done
  die "gestionnaire isolé non démarré ($3)"
}

rc=0
inh0=$(systemd-inhibit --list --no-pager 2>/dev/null | grep -c '^Omarchy ')
export OMM_TEST_WORK=$W OMM_TEST_FAKES=$TESTS/fakes
# Garde-fou : tout message du VRAI uwsm dans le journal pendant les tests = échec.
since="@$(date +%s)"
sleep 1
if [[ -z $only || $only == launcher ]]; then
  start_nested "$U" "$W/run" "omm-session-test-$$"
  "$TESTS/test-launcher.sh" || rc=1
  systemctl --user stop "omm-session-test-$$.scope" >/dev/null 2>&1
fi
if [[ -z $only || $only == isolation ]]; then
  start_nested "$W/units-4b2" "$W/run2" "omm-session-test2-$$"
  "$TESTS/test-isolation.sh" || rc=1
  systemctl --user stop "omm-session-test2-$$.scope" >/dev/null 2>&1
fi
sleep 1
real_uwsm=$(journalctl --user -t uwsm --since "$since" --no-pager -o cat 2>/dev/null | grep -c . || true)
if ((real_uwsm > 0)); then
  echo "ÉCHEC : le vrai uwsm a été appelé pendant les tests à faux uwsm ($real_uwsm ligne(s) de journal)"; rc=1
else
  echo "Garde-fou : aucun appel au vrai uwsm pendant les tests à faux uwsm (journal utilisateur vérifié)"
fi
# Chaîne réelle : le VRAI uwsm est appelé volontairement, uniquement contre le gestionnaire
# et le bus isolés ; il ne doit jamais viser /opt/omarchy ni le HOME réel.
if [[ -z $only || $only == real ]]; then
  export OMM_TEST_DIR=$TESTS OMM_TEST_REPO=$REPO
  since_real="@$(date +%s)"
  start_nested "$UR" "$W/run3" "omm-session-test3-$$" nested-bus.sh
  "$TESTS/test-real-uwsm.sh" || rc=1
  systemctl --user stop "omm-session-test3-$$.scope" >/dev/null 2>&1
  sleep 1
  outside=$(journalctl --user -t uwsm --since "$since_real" --no-pager -o cat 2>/dev/null | grep -E 'Command Line:' | grep -v "$W/" || true)
  if [[ -n $outside ]]; then echo "ÉCHEC : le vrai uwsm a visé un chemin hors du dossier de test : $outside"; rc=1
  else echo "Garde-fou : le vrai uwsm n'a visé que le dossier de test ($W)"; fi
fi
# Garde polkit et terminal : sans gestionnaire systemd (outils simulés / --print-id seul).
export OMM_TEST_REPO=$REPO
if [[ -z $only || $only == polkit ]]; then
  "$TESTS/test-polkit-guard.sh" || rc=1
fi
if [[ -z $only || $only == terminal ]]; then
  "$TESTS/test-terminal.sh" || rc=1
fi
# Dépendances d'exécution (5j) : listes, simulations enregistrées, préflight réel en lecture seule.
if [[ -z $only || $only == deps ]]; then
  "$TESTS/test-runtime-deps.sh" || rc=1
fi
# Sélecteur LightDM (5k) : vrais install.sh/uninstall.sh en root fictif sur une racine de test.
if [[ -z $only || $only == lightdm ]]; then
  "$TESTS/test-lightdm-sessions.sh" || rc=1
fi
# Lanceurs d'applications de la couche Mint (5l) : faux uwsm-app, rien n'est lancé.
if [[ -z $only || $only == launchers ]]; then
  "$TESTS/test-launchers.sh" || rc=1
fi
# Verrouillage (5m) : PAM de test (libpam, dossier de configuration temporaire), étape pam en
# root fictif, garde de veille avec moniteur simulé.
if [[ -z $only || $only == lock ]]; then
  "$TESTS/test-lock.sh" || rc=1
fi
# Panneau d'énergie (5n) : faux upower et faux /sys/class/power_supply, rien n'est lu du système.
if [[ -z $only || $only == battery ]]; then
  "$TESTS/test-battery-status.sh" || rc=1
fi
if [[ -z $only || $only == update ]]; then
  "$TESTS/test-update.sh" || rc=1
fi
# Garde-fou : aucun verrou d'inhibition « Omarchy » ajouté par les tests.
inh1=$(systemd-inhibit --list --no-pager 2>/dev/null | grep -c '^Omarchy ')
if ((inh1 != inh0)); then echo "ÉCHEC : verrous d'inhibition « Omarchy » : $inh0 avant les tests, $inh1 après"; rc=1
else echo "Garde-fou : aucun verrou d'inhibition ajouté par les tests ($inh0 avant et après)"; fi
exit "$rc"
