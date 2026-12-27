#!/bin/bash
# Gestionnaire systemd --user ISOLÉ (voir nested.sh) disposant d'un bus D-Bus de session
# PRIVÉ : dbus.socket/dbus.service du dossier d'unités (config sans activation de services).
# systemd ne s'inscrit sur le bus (org.freedesktop.systemd1) que via SES unités dbus.
# Usage : nested-bus.sh <dossier-unités> <dossier-run>
U=$1; R=$2
rm -rf "$R"; mkdir -p "$R/rt" "$R/cfg" "$R/nogen"; chmod 700 "$R/rt"
exec env -i HOME="$R" PATH=/usr/bin:/bin XDG_RUNTIME_DIR="$R/rt" XDG_CONFIG_HOME="$R/cfg" \
  DBUS_SESSION_BUS_ADDRESS="unix:path=$R/rt/bus" \
  SYSTEMD_UNIT_PATH="$R/rt/systemd/user:$U" SYSTEMD_GENERATOR_PATH="$R/nogen" \
  SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$R/nogen" \
  /usr/lib/systemd/systemd --user --unit=idle.target --log-target=console --log-level=notice
