# Mises à jour d'Omint par le Gestionnaire de mises à jour

`omint-tools` contient les outils propres à Omint, la clé publique et l'adresse du dépôt APT
`https://omint.loisy.fr/files/apt/`. L'ISO l'installe ; ensuite, chaque nouvelle version publiée
apparaît dans mintupdate avec les autres mises à jour.

## La clé (créée le 2027-01-01)

Empreinte : `5ABA 3A96 FBA5 AAA5 8A1C  3E56 176F 70D3 73A2 616B`. Clé maîtresse `[C]` (expire 2031-12-31) et
sous-clé de signature `[S]` (expire 2028-12-31).

- La **sous-clé** est dans `~/.local/share/omint-cle` sur le poste de publication (`sec#` : sans la maîtresse).
- La **maîtresse** et le certificat de révocation sont hors ligne (`maitresse-SECRET.asc`, `revoke.asc`),
  phrase de passe obligatoire, jamais sur le serveur de production.
- Sur le poste : `GNUPGHOME=~/.local/share/omint-cle gpg --list-secret-keys` doit montrer `sec#` et `ssb`.
- Renouveler la sous-clé avant son expiration (il faut la maîtresse) : `gpg --quick-set-expire EMPREINTE 2y SOUS-CLE`.
- Compromission : importer `revoke.asc`, créer une nouvelle clé, publier la nouvelle empreinte et un nouveau `omint-tools`.
- Cette clé permet d'installer n'importe quoi, en root, sur tous les Omint. Perdue, il faut que chaque utilisateur
  réinstalle le paquet à la main.

## Publier une version

1. Modifier les fichiers sous `iso/`, puis augmenter `iso/paquet/version` (27.1.0, 27.1.1…).
2. `iso/paquet/publier.sh` construit et signe dans `build/apt` ; `--envoyer` met en ligne.

Sibylle est un paquet à part, construit dans son dépôt (`tools/dev.sh deb`). Pour le mettre à jour, copier le
`.deb` dans `build/apt/pool` avant `publier.sh`, et dans `stage/debs` sur la machine de build (un seul à la fois).

## Omint déjà installés (avant ce paquet)

    curl -fLo /tmp/omint-tools.deb https://omint.loisy.fr/files/apt/omint-tools.deb
    sudo apt install /tmp/omint-tools.deb

## Hors du paquet

- `/opt/omarchy` (sauf les scripts d'`overlay-bin`) et la configuration des comptes existants
  (`~/.config/hypr-omarchy`) : seule une nouvelle ISO les apporte.
- Hyprland, le noyau et la base viennent de leurs propres dépôts.
