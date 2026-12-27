#!/bin/bash
# Gestionnaire systemd --user ISOLÉ (voir 4b-2). Usage : nested.sh <dossier-unités> <dossier-run>
U=$1; R=$2
rm -rf "$R"; mkdir -p "$R/rt" "$R/cfg" "$R/nogen"; chmod 700 "$R/rt"
exec env -i HOME="$R" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$R/rt" XDG_CONFIG_HOME="$R/cfg" \
  SYSTEMD_UNIT_PATH="$R/rt/systemd/user:$U" SYSTEMD_GENERATOR_PATH="$R/nogen" \
  SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$R/nogen" \
  /usr/lib/systemd/systemd --user --unit=idle.target --log-target=console --log-level=notice
