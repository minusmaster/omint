# omarchy-mint

Portage de l'environnement **Omarchy v4** (configuration Hyprland Lua + shell
quickshell) sur **Linux Mint 22.3**, dans une session LightDM séparée
« Hyprland (Omarchy) ». Cinnamon et la session Hyprland existante restent
inchangés.

> Document provisoire. La version complète (composants, versions, raccourcis,
> différences avec Omarchy natif, mise à jour, désinstallation, restauration)
> sera rédigée en phase 6.

## Architecture

```text
~/omarchy-mint/              source de vérité (ce dépôt)
/opt/omarchy/
├── qt/6.11.3/               Qt officiel isolé (seul quickshell l'utilise, via RPATH)
├── quickshell/0.3.1/        quickshell compilé contre ce Qt
├── upstream/v4.0.4/         Omarchy v4.0.4 intact (OMARCHY_PATH), jamais modifié
├── bin/                     couche Mint (prioritaire dans le PATH de la session)
└── libexec/                 lanceur de la session
~/.config/hypr-omarchy/      personnalisation Hyprland de la session Omarchy
~/.config/omarchy/           état et extensions Omarchy
```

Trois couches séparées :
- **Omarchy upstream** : `/opt/omarchy/upstream/<tag>` ;
- **Spécificités Mint** : `/opt/omarchy/bin` ;
- **Personnalisation** : `~/.config/hypr-omarchy`, `~/.config/omarchy`.

Interdit : `~/.config/hypr/hyprland.lua`. `install.sh` refuse de tourner si ce fichier existe.

## Utilisation

```bash
./install.sh --list                  # état des étapes
./install.sh --step <étape>          # étapes utilisateur
sudo ./install.sh --step <étape>     # étapes système [root]
scripts/baseline-verify.sh --diff    # comparer à l'état initial
./uninstall.sh                       # simulation du retrait
```

