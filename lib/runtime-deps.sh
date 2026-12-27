# omarchy-mint — dépendances d'exécution installées par apt (phase 5j).
# Listes dans versions.env : RUNTIME_APT_REQUESTED, RUNTIME_APT_PULLED (paquet|version),
# RUNTIME_APT_EXCLUDED (paquet). Utilisé par install.sh (étape runtime-deps), par le
# préflight et par tests/session/test-runtime-deps.sh. Aucune écriture ici.

# Arguments apt-get des paquets demandés, version épinglée : udiskie=2.5.2-2~build1
runtime_apt_install_args() {
  local e
  for e in "${RUNTIME_APT_REQUESTED[@]}"; do printf '%s=%s\n' "${e%%|*}" "${e#*|}"; done
}

# Version attendue d'un paquet des listes demandés/entraînés (vide sinon).
runtime_apt_expected_version() {
  local e
  for e in "${RUNTIME_APT_REQUESTED[@]}" "${RUNTIME_APT_PULLED[@]}"; do
    [[ ${e%%|*} == "$1" ]] && { echo "${e#*|}"; return 0; }
  done
  return 1
}

# Lit une simulation « apt-get -s install » sur l'entrée standard et affiche chaque
# écart (rien = transaction conforme) : suppression, mise à niveau, paquet hors des
# listes, version différente de l'épinglage, paquet exclu.
runtime_apt_sim_problems() {
  local action pkg rest v want x
  while read -r action pkg rest; do
    case $action in
      Remv|Purg) echo "$action $pkg" ;;
      Inst)
        for x in "${RUNTIME_APT_EXCLUDED[@]}"; do [[ $pkg == "$x" ]] && echo "Inst $pkg (paquet exclu)"; done
        # « Inst p [ancienne] (nouvelle … » : mise à niveau d'un paquet déjà présent.
        [[ $rest == \[* ]] && { echo "Inst $pkg (mise à niveau)"; continue; }
        v=${rest#(}; v=${v%% *}
        if want=$(runtime_apt_expected_version "$pkg"); then
          [[ $v == "$want" ]] || echo "Inst $pkg $v (attendu $want)"
        else
          echo "Inst $pkg $v (hors liste)"
        fi
        ;;
    esac
  done
}

# État installé : une ligne « OK|ÉCHEC<TAB>message » par paquet (demandés, entraînés, exclus).
runtime_apt_report() {
  local e p want v
  for e in "${RUNTIME_APT_REQUESTED[@]}" "${RUNTIME_APT_PULLED[@]}"; do
    p=${e%%|*}; want=${e#*|}
    v=$(dpkg-query -W -f '${db:Status-Abbrev}|${Version}' "$p" 2>/dev/null)
    if [[ $v == "ii |$want" ]]; then printf 'OK\tpaquet %s %s\n' "$p" "$want"
    else v=${v#*|}; printf 'ÉCHEC\tpaquet %s : « %s » au lieu de %s (install.sh --step runtime-deps)\n' "$p" "${v:-absent}" "$want"; fi
  done
  for p in "${RUNTIME_APT_EXCLUDED[@]}"; do
    v=$(dpkg-query -W -f '${db:Status-Abbrev}' "$p" 2>/dev/null)
    if [[ $v == ii* ]]; then printf 'ÉCHEC\t%s installé : concurrent de Quickshell pour org.freedesktop.Notifications\n' "$p"
    else printf 'OK\t%s absent (exclu)\n' "$p"; fi
  done
}
