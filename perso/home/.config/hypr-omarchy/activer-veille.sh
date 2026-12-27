#!/bin/bash
# À lancer une fois avec sudo. Lève le blocage de la veille posé le 2024-11-17, sans changer le
# comportement sur secteur : capot fermé = rien. Sur batterie, capot fermé = veille.
# Annuler : sudo systemctl mask sleep.target suspend.target ; sudo rm le fichier ci-dessous ;
# sudo systemctl reload systemd-logind
set -euo pipefail
((EUID == 0)) || { echo "À lancer avec sudo." >&2; exit 1; }
install -d /etc/systemd/logind.conf.d
printf '[Login]\nHandleLidSwitch=suspend\nHandleLidSwitchExternalPower=ignore\nHandleLidSwitchDocked=ignore\n' \
  >/etc/systemd/logind.conf.d/50-veille-batterie.conf
# Le capot d'abord, le déblocage ensuite : jamais de veille sur secteur entre les deux.
systemctl reload systemd-logind
systemctl unmask sleep.target suspend.target
echo "Veille possible : $(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend)"
