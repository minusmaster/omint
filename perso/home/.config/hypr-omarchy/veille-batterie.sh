#!/bin/bash
# Lancé par hypridle après 30 min d'inactivité, arrêté par lui à la reprise d'activité.
# Met en veille seulement si l'écran est verrouillé ET le PC sur batterie ; sinon revérifie
# chaque minute (secteur débranché ou verrouillage survenus plus tard).
ac=${VEILLE_AC:-/sys/class/power_supply/AC/online}
while true; do
  if [[ $(cat "$ac") == 0 && $(omarchy-shell lock isLocked 2>/dev/null) == true ]]; then
    ${VEILLE_CMD:-systemctl suspend}
    # Au réveil sans activité (ou si la veille est refusée) : un nouveau délai complet.
    sleep "${VEILLE_DELAI:-1800}"
  fi
  sleep "${VEILLE_PAS:-60}"
done
