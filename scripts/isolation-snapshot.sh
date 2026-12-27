#!/bin/bash
# Capture de tout ce qui pourrait faire fuir un Qt isolé dans le reste du
# système : variables d'environnement globales, éditeur de liens dynamiques,
# et bibliothèques Qt réellement chargées par une application Qt 6 système.
#
# Usage : scripts/isolation-snapshot.sh <dossier-de-sortie>
# Comparer deux captures : diff -r <avant> <après>
# Lecture seule, sans sudo.

set -euo pipefail
source "$(dirname "$0")/../lib/common.sh"
require_not_root

out="${1:?Usage: $0 <dossier-de-sortie>}"
mkdir -p "$out"
VARS=(QT_PLUGIN_PATH QML2_IMPORT_PATH QML_IMPORT_PATH QT_STYLE_OVERRIDE LD_LIBRARY_PATH PATH)

# 1. Fichiers qui définissent l'environnement global (système et utilisateur)
{
  for f in /etc/environment /etc/profile /etc/bash.bashrc /etc/security/pam_env.conf \
           /etc/profile.d/* /etc/environment.d/* /usr/lib/environment.d/* \
           "$HOME/.profile" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.pam_environment" \
           "$HOME"/.config/environment.d/*; do
    [[ -e $f ]] || continue
    printf '%s  %s\n' "$(sha256sum < "$f" | cut -d' ' -f1)" "$f"
  done
} > "$out/env-files.sha256"
manifest /etc/profile.d > "$out/etc-profile.d.manifest"

# 2. Valeurs effectives des variables sensibles
filter_vars() {
  local IFS='|'
  grep -E "^(${VARS[*]})=" || true
}
# Shell de connexion neuf, sans hériter de l'environnement de cette session.
env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL=/bin/bash TERM=dumb \
  bash -l -c 'env' 2>/dev/null | sort > "$out/.login-env"
for v in "${VARS[@]}"; do
  printf '%s=%s\n' "$v" "$(grep -E "^$v=" "$out/.login-env" | cut -d= -f2- || true)"
done > "$out/vars-login-shell.txt"
rm -f "$out/.login-env"
# Environnement du gestionnaire systemd utilisateur (hérité par les sessions).
systemctl --user show-environment 2>/dev/null | sort | filter_vars > "$out/vars-systemd-user.txt"
# Ce que produirait environment.d pour une nouvelle session.
gen=/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator
if [[ -x $gen ]]; then
  "$gen" 2>/dev/null | sort | filter_vars > "$out/vars-environment.d.txt"
fi

# 3. Éditeur de liens dynamiques
manifest /etc/ld.so.conf.d > "$out/etc-ld.so.conf.d.manifest"
sha256sum < /etc/ld.so.conf | cut -d' ' -f1 > "$out/etc-ld.so.conf.sha256"
sha256sum < /etc/ld.so.cache | cut -d' ' -f1 > "$out/etc-ld.so.cache.sha256"
ldconfig -p | grep -E 'libQt6(Core|Gui|Qml|Quick|WaylandClient)\.so\.6 ' | sed 's/^\s*//' | sort > "$out/ldconfig-qt6.txt"
if (( $(ldconfig -p | grep -c '/opt/omarchy') > 0 )); then
  echo "ALERTE : /opt/omarchy présent dans le cache ldconfig" > "$out/ldconfig-opt-omarchy.txt"
else
  echo "aucune entrée /opt/omarchy dans le cache ldconfig" > "$out/ldconfig-opt-omarchy.txt"
fi

# 4. Application Qt 6 système témoin : qt6ct
witness=/usr/bin/qt6ct
ldd "$witness" | grep -E 'libQt6' | sed 's/ (0x[0-9a-f]*)//; s/^\s*//' | sort > "$out/witness-ldd.txt"
# Lancée hors écran (aucune fenêtre), dans un environnement de session
# ordinaire, puis on lit les bibliothèques réellement projetées en mémoire.
QT_QPA_PLATFORM=offscreen "$witness" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 30); do
  grep -q 'libQt6Widgets' "/proc/$pid/maps" 2>/dev/null && break
  sleep 0.2
done
sleep 0.5
awk '$6 ~ /libQt6|\/qt6\/plugins|\/opt\/omarchy/ {print $6}' "/proc/$pid/maps" 2>/dev/null | sort -u > "$out/witness-maps.txt"
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

if grep -q '/opt/omarchy' "$out/witness-ldd.txt" "$out/witness-maps.txt"; then
  echo "ALERTE : l'application Qt système charge des fichiers de /opt/omarchy" > "$out/witness-verdict.txt"
elif grep -q '/usr/lib/x86_64-linux-gnu/libQt6Core.so.6' "$out/witness-maps.txt"; then
  echo "OK : qt6ct utilise $(readlink -f /usr/lib/x86_64-linux-gnu/libQt6Core.so.6) (Qt système)" > "$out/witness-verdict.txt"
else
  echo "INDÉTERMINÉ : libQt6Core non trouvée dans /proc/$pid/maps" > "$out/witness-verdict.txt"
fi
cat "$out/witness-verdict.txt"
