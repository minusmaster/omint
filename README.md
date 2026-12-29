<p align="center">
  <img src="logo-omint-trans.png" alt="Omint" width="260">
</p>

<h1 align="center">Omint</h1>

<p align="center">
  <b>Linux Mint 27 avec l'interface <a href="https://omarchy.org">Omarchy</a> : Hyprland, une barre légère, des thèmes, et aucun Cinnamon.</b><br>
  <i>Linux Mint 27 base, Omarchy desktop (Hyprland + Quickshell) instead of Cinnamon. Live ISO + installer. Documentation in French.</i>
</p>

---

## C'est quoi ?

Omint est une distribution **dérivée de Linux Mint 27 « Cinnamon »**. On garde ce que Mint fait bien (base Ubuntu stable, pilotes, installateur, imprimantes, Wi-Fi, mises à jour, Timeshift, Flatpak) et on remplace le bureau par **Omarchy** : un environnement Wayland tout au clavier, rapide et sobre, construit sur **Hyprland** et un shell **Quickshell**.

Le résultat : une session qui démarre en quelques secondes, une barre unique (espaces de travail, horloge, batterie, réseau, son, Bluetooth), des fenêtres en mosaïque, et un thème vert « Omint » cohérent du démarrage à l'écran de connexion.

<p align="center">
  <img src="docs/theme-omint.png" alt="Thème Omint" width="640">
</p>

## Télécharger

L'image ISO (environ 3,8 Go, UEFI) se télécharge ici : **[omint.loisy.fr](https://omint.loisy.fr)**.
La page donne aussi l'empreinte SHA-256 à vérifier :

```bash
sha256sum -c omint-27-64bit.iso.sha256
```

## Essayer en live (sans rien installer)

1. Écrire l'ISO sur une clé USB (8 Go minimum) avec `mintstick`, Balena Etcher ou `dd`.
2. Démarrer dessus en **UEFI**. Le démarrage affiche le logo Omint qui pulse.
3. La session **s'ouvre toute seule** (utilisateur `mint`, sans mot de passe) directement dans Omarchy, avec le thème Omint, l'horloge et les applets en français.
4. Pour installer, lancez **Install Omint** depuis le lanceur d'applications, ou la commande `omint-installer` dans un terminal. Une notification vous le rappelle au démarrage.

## Installer sur le disque

L'installateur est celui de Linux Mint, habillé aux couleurs d'Omint.

1. **Install Omint** : écran de bienvenue, puis langue et fuseau horaire.
2. Disposition du clavier.
3. Partitionnement : disque entier, ou manuel (EFI + `/`).
4. Nom, identifiant et mot de passe.
5. Copie des fichiers (quelques minutes), puis redémarrage en retirant la clé.

Au premier démarrage du système installé, l'écran de connexion LightDM affiche le fond Omint, puis la session Omarchy s'ouvre.

> **Ordinateur portable ou fixe** : un service (`omarchy-profil`) détecte la présence d'une batterie. Sur un portable, fermer le capot met en veille quand il tourne sur batterie (rien ne se passe sur secteur). Sur un PC fixe, aucun réglage de capot n'est appliqué.

## Ce qu'il y a dedans

| Domaine | Contenu |
|---|---|
| Bureau | **Hyprland** 0.57 + **Omarchy v4.0.4** (Quickshell 0.3.1, Qt 6.11), session « Hyprland (Omarchy) » via LightDM, `uwsm` |
| Base | Linux Mint 27 (Ubuntu), noyau et pilotes de Mint, **Cinnamon retiré** |
| Thème | **Omint** : palette verte, deux fonds d'écran, démarrage Plymouth animé, écran de connexion, installateur |
| Barre | Espaces de travail, horloge, indicateurs, batterie, réseau, son, Bluetooth, moniteur système, applets en français |
| Applications | Terminal `foot`, Nemo, Firefox, Thunderbird, Logithèque et **Flatpak** (Flathub), Timeshift, mises à jour Mint |
| Outils Omint | `omarchy-clavier` (raccourcis), `omarchy-ecrans` (écrans), voir ci-dessous |
| Pas inclus | Snap (bloqué volontairement, comme dans Mint) |

### Le clavier visuel des raccourcis (`SUPER + F1`)

Un clavier dessiné à l'écran : les touches qui ont un raccourci s'allument pour la combinaison choisie (Super, Ctrl, Alt, Maj).

- Survolez une touche pour voir ce qu'elle fait.
- Vue **par groupe** (fenêtres, espaces de travail, applications, son, système) avec recherche.
- **Déplacer, supprimer ou créer** un raccourci en deux clics, y compris les raccourcis d'Omarchy. Vos changements sont écrits dans un bloc géré de `~/.config/hypr-omarchy/bindings.lua` et peuvent être effacés d'un bouton.

### Le réglage des écrans (`omarchy-ecrans`, menu « Écrans »)

Les écrans se glissent à la souris (bords aimantés). Pour chacun : résolution et fréquence, échelle, rotation. Après « Appliquer », un retour automatique à l'état précédent a lieu au bout de 15 secondes si vous ne confirmez pas.

### Bluetooth, son, réseau

Gérés par les panneaux de la barre Omarchy (couplage Bluetooth, choix de la sortie audio et du micro, Wi-Fi). Les outils réseau et imprimantes de Mint restent disponibles.

## Où en est le projet ? (franchement)

| | État |
|---|---|
| Démarrage du live en UEFI (QEMU), Plymouth, session automatique, thème | **Testé** |
| Lancement de l'installateur avec l'habillage Omint | **Testé** |
| Installation complète sur un disque réel | **Pas encore testée** |
| Démarrage BIOS (legacy) | **Pas encore testé** |
| Wi-Fi et Bluetooth sur du matériel réel depuis le live | **Pas encore testé** |
| Clavier visuel et réglage des écrans (affichage sur un écran, un seul testé) | **Testés sur une machine** | (interface en français ou en anglais selon la langue de la session)

Utilisez-le d'abord dans une machine virtuelle ou sur une machine dont vous pouvez perdre les données. Les retours et les rapports de bugs sont les bienvenus dans les *Issues*.

## Construire l'ISO soi-même

Le dossier [`iso/`](iso/) contient tout ce qui transforme l'ISO officielle de Linux Mint 27 Cinnamon en Omint : extraction, chroot de provisionnement, suppression de Cinnamon, habillage, `mksquashfs` et `xorriso` (hybride BIOS/UEFI).

```bash
# Sur une machine de build Linux (root, 25 Go libres, réseau) :
sudo BASE=/chemin/de/travail ./iso/build-iso.sh extract provision pack
```

Prérequis, à connaître avant de s'y lancer :

- l'ISO d'origine `linuxmint-27-cinnamon-64bit.iso` (vérifiez sa somme SHA-256 sur le site de Mint) dans `$BASE` ;
- un dossier `stage/opt-omarchy` : l'arbre `/opt/omarchy` (Omarchy, Qt 6.11 et Quickshell compilés) tel que le produit `install.sh` sur une machine Mint 27 ; voir [`docs/PORTAGE.md`](docs/PORTAGE.md) ;
- `stage/font-jbm/` (police JetBrainsMono Nerd Font) et le paquet `uwsm` 0.26.4 épinglé ;
- le motif `LEAK_PATTERN` (par défaut, le nom de l'utilisateur qui lance le build) : le build échoue si ce nom se retrouve dans l'image.

Je n'ai pas reproduit le build depuis zéro sur une machine vierge : la procédure est celle qui a servi à produire l'ISO, mais elle suppose l'arbre `stage/` déjà préparé.

Le thème et les logos se régénèrent avec `iso/tools/gen-branding.sh` à partir de `logo-omint-trans.png`.

## Organisation du dépôt

```text
iso/        remastérisation : build-iso.sh, provision.sh, habillage, outils Omint
config/     configuration Hyprland (Lua) et Omarchy de la session
overlay/    scripts Omarchy adaptés à Mint (batterie, mises à jour, lanceurs)
patches/    correctifs appliqués à Omarchy upstream
perso/      réglages génériques copiés dans l'image (barre, veille)
scripts/    outils d'installation, de contrôle et applets en français
tests/      tests des scripts de session
docs/       notes de portage d'Omarchy sur Mint
```

## Remerciements et licences

- **[Omarchy](https://omarchy.org)** (DHH / 37signals), licence MIT : l'interface.
- **[Hyprland](https://hyprland.org)** (BSD-3), **[Quickshell](https://quickshell.org)** (LGPL-3), **Qt** (LGPL-3), **uwsm**, **foot**.
- **[Linux Mint](https://linuxmint.com)** et **Ubuntu** : la base de la distribution.
- **[Odysseus](https://github.com/ToFpon/Odysseus)** (ToFpon), licence **GPL-3.0** : le gestionnaire de fichiers par défaut. Une copie de ses sources (commit `226f7ca`) est dans `iso/odysseus/`, sous sa propre licence (`iso/odysseus/LICENSE`), indépendante de la licence MIT du reste du dépôt.
- Le code propre à Omint (ce dépôt) est sous licence **MIT** (voir [`LICENSE`](LICENSE)). Le logo et le thème Omint sont fournis avec ce dépôt sous la même licence.

Omint n'est ni affilié à Linux Mint ni approuvé par lui. « Linux Mint » est une marque de son propriétaire : le nom a été retiré de l'image, qui indique seulement être basée sur cette distribution.
