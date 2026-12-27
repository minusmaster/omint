# omarchy-mint — entrées de session LightDM (phase 5k).
# Configuration : versions.env (LIGHTDM_*). Utilisé par install.sh (étape session),
# uninstall.sh, le préflight et tests/session/test-lightdm-sessions.sh.
#
# Masquage des entrées Hyprland du paquet hyprland : détournement dpkg LOCAL
# (dpkg-divert --local --rename), jamais de suppression. LightDM (liblightdm) ne lit que
# les fichiers *.desktop de /usr/share/lightdm/sessions, /usr/share/xsessions et
# /usr/share/wayland-sessions (sessions-directory par défaut) et ignore ceux marqués
# Hidden=true ou NoDisplay=true : le fichier renommé <nom>.desktop<suffixe> n'est plus lu.
#
# En mode simulation (OMM_SIM_ROOT, voir lib/common.sh), la racine du système et la base
# dpkg sont redirigées vers $OMM_SIM_ROOT/sysroot et $OMM_SIM_ROOT/dpkg.
SES_ROOT=${OMM_SIM_ROOT:+$OMM_SIM_ROOT/sysroot}
SES_ADMINDIR=${OMM_SIM_ROOT:+$OMM_SIM_ROOT/dpkg}
SES_ADMINDIR=${SES_ADMINDIR:-/var/lib/dpkg}
SES_DIRS=(/usr/share/lightdm/sessions /usr/share/xsessions /usr/share/wayland-sessions)

ses_err() { printf 'ERREUR : %s\n' "$*" >&2; return 1; }
ses_path() { printf '%s%s' "$SES_ROOT" "$1"; }  # chemin système → chemin réel (racine éventuelle)
ses_divert() { LC_ALL=C dpkg-divert --admindir "$SES_ADMINDIR" --instdir "${SES_ROOT:-/}" "$@"; }
ses_record() { :; }  # redéfini par install.sh pour journaliser (action, chemin, détail)

# Valeur d'une clé du groupe [Desktop Entry].
ses_key() { # $1 fichier, $2 clé
  awk -v k="$2" '/^\[/{g=($0=="[Desktop Entry]")} g && index($0, k"=")==1 {print substr($0, length(k)+2); exit}' "$1"
}

# Paquet propriétaire d'un chemin selon dpkg (lignes de détournement ignorées).
ses_owner() {
  LC_ALL=C dpkg-query --admindir "$SES_ADMINDIR" -S "$1" 2>/dev/null |
    awk -v p="$1" '/diversion/{next} {i=index($0, ": "); if (i && substr($0, i+2)==p) print substr($0, 1, i-1)}'
}

# Noms (Name=) des sessions que LightDM propose, triés, un par ligne.
ses_visible() {
  local d f
  for d in "${SES_DIRS[@]}"; do
    for f in "$(ses_path "$d")"/*.desktop; do
      [[ -f $f ]] || continue
      [[ $(ses_key "$f" Hidden) == true || $(ses_key "$f" NoDisplay) == true ]] && continue
      ses_key "$f" Name
    done
  done | LC_ALL=C sort
}

# État du détournement d'une entrée : none | ours | other:<paquet>:<cible>
ses_diversion_state() {
  local pkg to
  pkg=$(ses_divert --listpackage "$1")
  [[ -n $pkg ]] || { echo none; return; }
  to=$(ses_divert --truename "$1")
  if [[ $pkg == LOCAL && $to == "$1$LIGHTDM_DIVERT_SUFFIX" ]]; then echo ours; else echo "other:$pkg:$to"; fi
}

# Contrôle préalable (aucune écriture) ; $1 = entrée Omarchy du dépôt.
ses_check() {
  local src=$1 target e p name pkg st
  [[ $(ses_key "$src" Name) == "Hyprland (Omarchy)" ]] || ses_err "$src : Name= inattendu" || return 1
  [[ $(ses_key "$src" Exec) == /opt/omarchy/libexec/omarchy-mint-session ]] || ses_err "$src : Exec= inattendu" || return 1
  target=$(ses_path "$LIGHTDM_SESSION_FILE")
  [[ ! -e $target ]] || cmp -s "$src" "$target" ||
    ses_err "$LIGHTDM_SESSION_FILE existe et diffère du dépôt : non écrasé" || return 1
  for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do
    IFS='|' read -r p name pkg <<<"$e"
    st=$(ses_diversion_state "$p")
    case $st in
      ours) ;;
      none)
        [[ -f $(ses_path "$p") ]] || ses_err "$p absent : entrée inconnue, rien n'est fait" || return 1
        [[ $(ses_key "$(ses_path "$p")" Name) == "$name" ]] || ses_err "$p : Name= différent de « $name »" || return 1
        [[ $(ses_owner "$p") == "$pkg" ]] || ses_err "$p : propriétaire dpkg « $(ses_owner "$p") » au lieu de $pkg" || return 1
        [[ ! -e $(ses_path "$p$LIGHTDM_DIVERT_SUFFIX") ]] || ses_err "$p$LIGHTDM_DIVERT_SUFFIX existe déjà" || return 1
        ;;
      *) ses_err "$p : détournement étranger ($st), non modifié" || return 1 ;;
    esac
  done
}

# Installation idempotente : entrée Omarchy + détournements. Chaque changement est
# signalé à ses_record. Aucune écriture si ses_check échoue.
ses_apply() {
  local src=$1 target e p
  ses_check "$src" || return 1
  target=$(ses_path "$LIGHTDM_SESSION_FILE")
  if [[ -e $target ]]; then
    echo "déjà présent : $LIGHTDM_SESSION_FILE"
  else
    install -m 0644 "$src" "$target" || return 1
    ses_record sessionfile "$LIGHTDM_SESSION_FILE" ""
    echo "installé : $LIGHTDM_SESSION_FILE"
  fi
  for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do
    p=${e%%|*}
    if [[ $(ses_diversion_state "$p") == ours ]]; then
      echo "déjà masqué : $p"
    else
      ses_divert --local --rename --divert "$p$LIGHTDM_DIVERT_SUFFIX" --add "$p" >/dev/null || return 1
      ses_record divert "$p" "$p$LIGHTDM_DIVERT_SUFFIX"
      echo "masqué : $p → $p$LIGHTDM_DIVERT_SUFFIX (détournement dpkg local)"
    fi
  done
}

# Retrait d'UN détournement posé par omarchy-mint (sinon : rien).
ses_undivert() {
  local st
  st=$(ses_diversion_state "$1")
  case $st in
    ours) ses_divert --local --rename --remove "$1" >/dev/null && echo "rétabli : $1" ;;
    none) echo "aucun détournement : $1" ;;
    *) echo "détournement étranger conservé : $1 ($st)"; return 1 ;;
  esac
}

# Retrait complet : détournements d'omarchy-mint, puis entrée Omarchy si identique au dépôt.
ses_remove() {
  local src=$1 e target rc=0
  for e in "${LIGHTDM_HIDDEN_SESSIONS[@]}"; do ses_undivert "${e%%|*}" || rc=1; done
  target=$(ses_path "$LIGHTDM_SESSION_FILE")
  if [[ ! -e $target ]]; then echo "absent : $LIGHTDM_SESSION_FILE"
  elif cmp -s "$src" "$target"; then rm -f -- "$target" && echo "supprimé : $LIGHTDM_SESSION_FILE"
  else echo "modifié depuis l'installation, conservé : $LIGHTDM_SESSION_FILE"; rc=1; fi
  return $rc
}

# --- ~/.dmrc : dernière session mémorisée (5k) -------------------------------------
# Migration Session=hyprland-uwsm → Session=hyprland-omarchy, UNIQUEMENT si le fichier
# existe (fichier ordinaire, pas un lien), contient exactement une ligne Session= et que
# c'est « Session=hyprland-uwsm » dans la section [Desktop]. Toutes les autres lignes sont
# conservées à l'octet près ; propriétaire et droits conservés ; jamais de création.
# Journal : dmrc <chemin> <sha256 après migration>|<sauvegarde de l'original>.
# Retrait : l'original n'est restauré que si le fichier est EXACTEMENT celui laissé par la
# migration ; sinon (modifié depuis) il est conservé tel quel.
ses_dmrc_path() {
  # Même utilisateur cible qu'AccountsService (ses_target_user), jamais root.
  local u
  if [[ -n ${OMM_SIM_ROOT:-} ]]; then echo "$OMM_SIM_ROOT/home/.dmrc"; return; fi
  u=$(ses_target_user) || return 1
  echo "$(getent passwd "$u" | cut -d: -f6)/.dmrc"
}

ses_dmrc_eligible() { # $1 fichier
  [[ -f $1 && ! -L $1 ]] || return 1
  [[ $(grep -c '^Session=' "$1") == 1 ]] || return 1
  [[ $(ses_key_in "$1" Desktop Session) == "$LIGHTDM_DMRC_FROM" ]] && grep -qx "Session=$LIGHTDM_DMRC_FROM" "$1"
}

ses_key_in() { # $1 fichier, $2 groupe, $3 clé
  awk -v grp="[$2]" -v k="$3" '/^\[/{g=($0==grp)} g && index($0, k"=")==1 {print substr($0, length(k)+2); exit}' "$1"
}

ses_dmrc_migrate() { # $1 dossier de sauvegarde
  local f b tmp after
  f=$(ses_dmrc_path) || return 1
  if [[ ! -e $f && ! -L $f ]]; then echo "~/.dmrc absent : rien à faire (aucune création)"; return 0; fi
  if ! ses_dmrc_eligible "$f"; then
    echo "~/.dmrc : pas de « Session=$LIGHTDM_DMRC_FROM » seule dans [Desktop] : inchangé"; return 0
  fi
  mkdir -p "$1" || return 1
  b="$1/dmrc.avant-session-$(date +%Y%m%d-%H%M%S)"
  cp -p -- "$f" "$b" || return 1
  tmp="$f.omarchy-mint.tmp"
  sed "s/^Session=$LIGHTDM_DMRC_FROM\$/Session=$LIGHTDM_DMRC_TO/" "$f" >"$tmp" &&
    chown --reference="$f" "$tmp" && chmod --reference="$f" "$tmp" || { rm -f -- "$tmp"; return 1; }
  # Contrôle : une seule ligne diffère, et c'est la ligne Session=.
  [[ $(diff "$f" "$tmp" | grep -c '^[<>]') == 2 && $(diff "$f" "$tmp" | grep '^>') == "> Session=$LIGHTDM_DMRC_TO" ]] ||
    { rm -f -- "$tmp"; ses_err "~/.dmrc : migration inattendue, inchangé"; return 1; }
  mv -f -- "$tmp" "$f" || return 1
  after=$(sha256sum <"$f" | cut -d' ' -f1)
  ses_record dmrc "$f" "$after|$b"
  echo "~/.dmrc : Session=$LIGHTDM_DMRC_FROM → Session=$LIGHTDM_DMRC_TO (original : $b)"
}

ses_dmrc_restore() { # $1 chemin, $2 détail du journal
  local f=$1 after=${2%%|*} b=${2#*|} tmp
  if [[ ! -e $f ]]; then echo "$f absent : rien à restaurer"; return 0; fi
  if [[ $(sha256sum <"$f" | cut -d' ' -f1) != "$after" ]]; then
    echo "$f modifié depuis l'installation : conservé tel quel (original : $b)"; return 0
  fi
  [[ -f $b ]] || { ses_err "sauvegarde absente : $b ; $f conservé"; return 1; }
  tmp="$f.omarchy-mint.tmp"
  cp -p -- "$b" "$tmp" && mv -f -- "$tmp" "$f" && echo "$f restauré à l'identique ($b)"
}

# --- AccountsService : dernière session lue par LightDM (5k) --------------------------
# Source principale de LightDM (~/.dmrc n'est qu'une copie). API D-Bus officielle
# uniquement (bus système) : FindUserById → objet utilisateur ; propriété XSession ;
# SetXSession. Jamais d'écriture dans /var/lib/AccountsService, aucune autre propriété.
# Migration seulement si XSession vaut exactement « hyprland-uwsm » ; vide ou autre valeur :
# rien. Journal : accountsservice <uid> <utilisateur>|<ancienne>|<nouvelle>|<objet>.
# Retrait : ancienne valeur remise seulement si XSession vaut encore la nouvelle.
# En simulation, busctl est remplacé par $OMM_SIM_BUSCTL (faux service de test) ; sans lui,
# AccountsService est considéré indisponible (jamais le vrai bus depuis une simulation).
if [[ -n ${OMM_SIM_ROOT:-} ]]; then SES_BUSCTL=${OMM_SIM_BUSCTL:-false}; else SES_BUSCTL=/usr/bin/busctl; fi
SES_AS=org.freedesktop.Accounts

ses_as() { "$SES_BUSCTL" --system "$@"; }

# Utilisateur cible : l'utilisateur qui a lancé sudo/pkexec (invoking_user), jamais root.
ses_target_user() {
  local u
  u=$(invoking_user 2>/dev/null)
  [[ -n $u ]] || ses_err "utilisateur appelant inconnu : lancer l'étape avec sudo depuis le compte concerné" || return 1
  [[ $(id -u "$u" 2>/dev/null) != 0 ]] || ses_err "utilisateur appelant = root : refusé" || return 1
  getent passwd "$u" >/dev/null || ses_err "utilisateur $u inconnu" || return 1
  echo "$u"
}

# Lecture seule : SES_AS_USER, SES_AS_UID, SES_AS_PATH, SES_AS_VALUE. Échec = indisponible.
ses_as_probe() {
  local out
  SES_AS_USER=$(ses_target_user) || return 1
  SES_AS_UID=$(id -u "$SES_AS_USER")
  out=$(ses_as call "$SES_AS" /org/freedesktop/Accounts "$SES_AS" FindUserById x "$SES_AS_UID" 2>&1) ||
    ses_err "AccountsService indisponible ou utilisateur $SES_AS_USER introuvable : $out" || return 1
  [[ $out =~ ^o\ \"(/org/freedesktop/Accounts/[A-Za-z0-9_]+)\"$ ]] || ses_err "réponse FindUserById inattendue : $out" || return 1
  SES_AS_PATH=${BASH_REMATCH[1]}
  SES_AS_VALUE=$(ses_as_read "$SES_AS_PATH") || return 1
}

ses_as_read() { # $1 objet → valeur de XSession
  local out
  out=$(ses_as get-property "$SES_AS" "$1" "$SES_AS.User" XSession 2>&1) || ses_err "lecture XSession impossible : $out" || return 1
  [[ $out =~ ^s\ \"([A-Za-z0-9._-]*)\"$ ]] || ses_err "valeur XSession inattendue : $out" || return 1
  echo "${BASH_REMATCH[1]}"
}

ses_as_set() { # $1 objet, $2 valeur ; relit pour vérifier
  ses_as call "$SES_AS" "$1" "$SES_AS.User" SetXSession s "$2" >/dev/null 2>&1 || ses_err "SetXSession(« $2 ») a échoué" || return 1
  [[ $(ses_as_read "$1") == "$2" ]] || ses_err "XSession ne vaut pas « $2 » après SetXSession" || return 1
}

# Après ses_as_probe. Première écriture de l'étape : un échec ne laisse rien de modifié.
ses_as_migrate() {
  case $SES_AS_VALUE in
    "$LIGHTDM_DMRC_FROM")
      ses_as_set "$SES_AS_PATH" "$LIGHTDM_DMRC_TO" || return 1
      ses_record accountsservice "$SES_AS_UID" "$SES_AS_USER|$LIGHTDM_DMRC_FROM|$LIGHTDM_DMRC_TO|$SES_AS_PATH"
      echo "AccountsService ($SES_AS_USER) : XSession $LIGHTDM_DMRC_FROM → $LIGHTDM_DMRC_TO" ;;
    "$LIGHTDM_DMRC_TO") echo "AccountsService ($SES_AS_USER) : XSession vaut déjà $LIGHTDM_DMRC_TO : rien" ;;
    "") echo "AccountsService ($SES_AS_USER) : XSession vide : rien (aucune création)" ;;
    *) echo "AccountsService ($SES_AS_USER) : XSession « $SES_AS_VALUE » : inchangé" ;;
  esac
}

ses_as_restore() { # $1 uid, $2 détail du journal
  local user old new obj cur out
  IFS='|' read -r user old new obj <<<"$2"
  out=$(ses_as call "$SES_AS" /org/freedesktop/Accounts "$SES_AS" FindUserById x "$1" 2>&1) ||
    ses_err "AccountsService indisponible : XSession de $user non restaurée ($out)" || return 1
  [[ $out == "o \"$obj\"" ]] || ses_err "objet AccountsService de $user changé ($out) : non restauré" || return 1
  cur=$(ses_as_read "$obj") || return 1
  if [[ $cur == "$new" ]]; then
    ses_as_set "$obj" "$old" && echo "AccountsService ($user) : XSession $new → $old (restauré)"
  elif [[ $cur == "$old" ]]; then
    echo "AccountsService ($user) : XSession vaut déjà $old"
  else
    echo "CONFLIT AccountsService ($user) : XSession vaut « $cur » (changé depuis l'installation) : conservé, $old non restauré"
  fi
}
