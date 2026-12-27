# tests/session — tests du lanceur de session omarchy-mint

```
tests/session/run.sh [--uwsm-deb FICHIER] [--keep] [--only launcher|isolation|real|polkit|terminal|deps|lightdm|launchers|lock]
```

- `test-launcher.sh` : 92 contrôles de `overlay/libexec/omarchy-mint-session`
  (phase 4b-4) — commande uwsm exacte et environnement (rejeu 4b-1), 8 combinaisons
  d'états initiaux de hypridle/swaync/waybar, service en échec, target XDG déjà
  masqué, échecs d'uwsm et de start-hyprland, TERM et INT, reprise après SIGKILL,
  `graphical-session.target` actif/inactif, erreurs préalables.
- `test-isolation.sh` : 8 contrôles (rejeu du banc 4b-2, mécanismes systemd seuls).
- `test-real-uwsm.sh` : 11 contrôles (5h) — chaîne RÉELLE : lanceur → vrai `/usr/bin/uwsm`
  0.26.4 → vrai `/usr/bin/start-hyprland` → faux Hyprland (`fakes-hyprland/`), dans un
  gestionnaire isolé avec bus D-Bus privé (`nested-bus.sh`, `fixtures/test-bus.conf` : aucune
  activation de services). Vérifie l'`ExecStart` généré par uwsm, les arguments reçus par
  `start-hyprland` et par Hyprland (`-c …/hypr-omarchy/hyprland.lua`), des appâts
  `~/.config/hypr/hyprland.{conf,lua}` jamais utilisés, le PATH (couche Mint en tête malgré
  un `~/.profile`), `Hyprland --verify-config` sur la configuration transmise, l'arrêt et
  le nettoyage. Garde-fous : aucun vrai Hyprland accessible dans le PATH du test (arrêt
  sinon) ; le vrai uwsm ne doit viser que le dossier de test (journal vérifié). L'ancienne
  commande (`-- start-hyprland -- -c …`) y échoue (6/11) : reproduction de l'incident réel.

- `test-polkit-guard.sh` : 11 contrôles (5i) — VRAI `overlay/libexec/omarchy-mint-polkit-guard`
  avec polkitd, logind, journal et `omarchy-restart-shell` simulés (`fakes-polkit/`) : agent
  tiers présent au démarrage (aucune relance tant que la session d'affichage est l'autre
  session), disparition de l'agent tiers (une seule relance, agent Omarchy enregistré),
  enregistrement réussi d'emblée (aucune action), agent tiers dans la session Omarchy elle-même
  (3 relances au plus, abandon, agent tiers jamais touché), conditions d'arrêt. Un garde
  inerte (comportement upstream) y échoue : 6/11.
- `test-terminal.sh` : 6 contrôles (5i) — VRAI xdg-terminal-exec v0.14.3 (`--print-id` seul),
  HOME de test reproduisant `~/.config/xdg-terminals.list` (GNOME Terminal) : avant
  correction GNOME Terminal ; avec `hyprland-xdg-terminals.list` foot pour Hyprland ;
  Cinnamon et contexte sans bureau inchangés ; listes partagées intactes.
- `test-runtime-deps.sh` : 17 contrôles (5j) — dépendances d'exécution (`udiskie`) :
  liste fermée de `versions.env` (udiskie 2.5.2-2~build1, python3-docopt 0.6.2-6),
  `--no-install-recommends` sur chaque `apt-get install` de l'étape `runtime-deps`,
  notification-daemon exclu (et bien recommandé par udiskie, d'où l'option), contrôle des
  simulations apt (sortie réelle enregistrée ; paquet exclu, hors liste, autre version,
  suppression, mise à niveau refusés), puis VRAI préflight `--quick` avec un faux
  `dpkg-query` (`fakes-dpkg/`) : udiskie présent, absent, autre version, notification-daemon
  installé. Aucune transaction apt réelle.
- `test-lightdm-sessions.sh` : 40 contrôles (5k) — VRAIS `install.sh --step session` et
  `uninstall.sh` en root fictif (`unshare -r`, mode `OMM_SIM_ROOT`) sur une racine et une base
  dpkg de test copiées du réel : sélecteur réduit à Cinnamon ×3 + « Hyprland (Omarchy) », aucune
  entrée « Hyprland » ni « Hyprland (uwsm-managed) », `Exec=` exact, fichiers du paquet intacts
  sous le nom détourné, journal, idempotence, mise à jour du paquet hyprland (faux paquet,
  `fakeroot dpkg -i`), refus sans écriture (entrée inattendue, fichier ou détournement
  étranger), désinstallation ciblée et complète (détournement tiers conservé, racine revenue à
  l'identique), `~/.config/hypr` et vrai système inchangés ; `~/.dmrc` de test : migration
  de la seule ligne `Session=hyprland-uwsm`, idempotence, restauration exacte, modification
  ultérieure non écrasée, autres valeurs / absence / lien symbolique non touchés.
  AccountsService par faux service D-Bus (`fakes-accounts/busctl`) : migration de XSession
  pour l'utilisateur appelant (`SUDO_USER`, jamais root), autres valeurs et vide non touchés,
  aucune autre propriété modifiée, restauration conditionnelle et conflit signalé, pannes
  (service absent, SetXSession refusé) sans aucune modification, idempotence ; vrai
  AccountsService relu et inchangé.
- `test-launchers.sh` : 15 contrôles (5l) — VRAIS lanceurs de la couche Mint avec de faux
  `uwsm-app`/`systemd-run`/`xdg-settings`/`hyprctl` (`fakes-launchers/`, rien n'est lancé) et
  de faux navigateurs : navigateur et applications web avec une entrée `Exec=firejail …` (la
  version upstream, rejouée, ne lance que « firejail »), navigation privée (Chromium, Firefox),
  guillemets et codes %, Nemo, GNOME Calculator (omacalc), Xed (omawrite), Rhythmbox
  (Spotify absent), lanceurs absents du PATH standard (Cinnamon).
- `test-lock.sh` : 18 contrôles (5m) — fichier PAM `system/pam.d/omarchy-lock-password` avec la
  VRAIE libpam sur un dossier de configuration de test (`pam-check.py`, mot de passe faux →
  PAM_AUTH_ERR, comme `cinnamon-screensaver`), étape `pam` et désinstallation en root fictif,
  garde de veille avec un faux moniteur (`fakes-lock/`) ; vrai `/etc/pam.d` inchangé. Dans les
  autres tests, le garde de veille est remplacé par `fakes/omarchy-mint-sleep-lock-guard`
  (garde-fou : aucun verrou d'inhibition « Omarchy » ajouté).

Durée : environ 3 minutes. Code de sortie 0 si tout passe.

## Garanties

- **Aucun effet sur le système réel** : un gestionnaire `systemd --user` isolé
  (`nested.sh` : `SYSTEMD_UNIT_PATH` limité à un dossier temporaire, aucun
  générateur, `XDG_RUNTIME_DIR` temporaire) tourne dans une portée transitoire
  (`systemd-run --user --scope -p Delegate=yes`), arrêtée à la fin ; le lanceur et
  les tests n'adressent que ce gestionnaire.
- Unités : copies des cibles systemd du système, des unités d'uwsm 0.26.4 (paquet
  vérifié par SHA-256, extrait, jamais installé ; téléchargé par `apt-get download`
  si `--uwsm-deb` est omis), des démarrages XDG produits par le vrai générateur, et
  des unités hypridle/swaync/waybar figées dans `fixtures/`. Tout `ExecStart` est
  remplacé par `/bin/sleep infinity` : aucun vrai programme n'est lancé.
- `fakes/` : faux `uwsm` (reproduit la garde `is_active()` et le cycle de session
  d'uwsm), faux `start-hyprland` et `logger`.
- Le lanceur testé est une copie dont seul le préfixe `/opt/omarchy` est remplacé.
- Aucun sudo ; tout est écrit dans `$TMPDIR/omm-session-test.*`, supprimé à la fin
  (`--keep` pour le conserver).

Prérequis : session graphique avec gestionnaire systemd utilisateur, référence
`build/omarchy-v4.0.4`, `dpkg-deb`, `systemd-run`.

Les lignes « Processus arrêté » affichées par bash sont attendues (SIGKILL volontaire
du test 7, arrêt des portées).
