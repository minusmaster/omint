#!/bin/bash
# Omint : remastérise l'ISO Linux Mint 27 Cinnamon en ISO « Omint » (session Hyprland/Omarchy, sans Cinnamon).
# À lancer en root sur la machine de build. Étapes : extract provision pack (défaut : toutes).
#   BASE/ISO_IN/STAGE/OUT modifiables par l'environnement. STAGE contient opt-omarchy/ et font-jbm/.
set -euo pipefail
((EUID == 0)) || { echo "À lancer avec sudo." >&2; exit 1; }
BASE=${BASE:-/srv/projects/omarchy-iso}
ISO_IN=${ISO_IN:-$BASE/linuxmint-27-cinnamon-64bit.iso}
STAGE=${STAGE:-$BASE/stage}
REPO=${REPO:-$BASE/repo}
OUT=${OUT:-$BASE/omint-27-64bit.iso}
W=$BASE/work; ROOT=$W/rootfs; TREE=$W/iso
LABEL="Omint 27 64-bit"
steps=("$@"); ((${#steps[@]})) || steps=(extract provision pack)
has() { printf '%s\n' "${steps[@]}" | grep -qx "$1"; }
umount_all() { "$REPO/iso/chroot-mount.sh" down "$ROOT" 2>/dev/null || true; }
trap umount_all EXIT

if has extract; then
  umount_all
  rm -rf "$W"; mkdir -p "$W"
  mkdir -p /mnt/iso-src; mountpoint -q /mnt/iso-src || mount -o loop,ro "$ISO_IN" /mnt/iso-src
  rsync -a --exclude casper/filesystem.squashfs /mnt/iso-src/ "$TREE/"
  unsquashfs -f -d "$ROOT" /mnt/iso-src/casper/filesystem.squashfs
  dd if="$ISO_IN" of="$W/isohdpfx.bin" bs=432 count=1 status=none   # MBR hybride de l'ISO d'origine
  umount /mnt/iso-src
fi

if has provision; then
  umount_all
  # Couche Omarchy construite et validée sur le X250 (Mint 27), propriétaire root.
  rsync -a --delete "$STAGE/opt-omarchy/" "$ROOT/opt/omarchy/"
  chown -R 0:0 "$ROOT/opt/omarchy"
  rm -rf "$ROOT/tmp/font-jbm" "$ROOT/tmp/iso-src"; cp -a "$STAGE/font-jbm" "$ROOT/tmp/font-jbm"
  mkdir -p "$ROOT/tmp/iso-src"
  rsync -a --exclude build --exclude state --exclude .git --exclude 'logo-Omint.png' "$REPO/" "$ROOT/tmp/iso-src/"
  # Réglages génériques seulement : le module « command » et les clones personnels sont retirés.
  rm -rf "$ROOT/opt/omarchy/perso"; mkdir -p "$ROOT/opt/omarchy/perso"
  cp -a "$REPO/perso/installer.sh" "$REPO/perso/home" "$ROOT/opt/omarchy/perso/"
  install -m 0755 "$REPO/scripts/applets-fr.py" "$ROOT/opt/omarchy/perso/applets-fr.py"
  python3 -I - "$ROOT/opt/omarchy/perso/home/.config/omarchy/shell.json" <<'PY'
import json, sys
p = sys.argv[1]; c = json.load(open(p))
for side, items in c["bar"]["layout"].items():
    c["bar"]["layout"][side] = [i for i in items if i.get("type") != "command" or i.get("id") == "scratchpad"]
right = c["bar"]["layout"]["right"]   # bouton de Sibylle, après la zone de notification
right.insert([i.get("id") for i in right].index("omarchy.tray") + 1, {
    "id": "sibylle", "type": "command", "text": "\U000f030b", "fontSize": 14,
    "tooltip": "Sibylle : mots de passe\nClic : rechercher et copier\nClic droit : dérivation rapide",
    "onClick": "sibylle --launcher", "onRightClick": "sibylle --launcher --quick"})
c["cloneSourceRestores"] = []
json.dump(c, open(p, "w"), indent=2, ensure_ascii=False)
PY
  install -m 0644 "$STAGE/debs/uwsm_0.26.4-1ppa1_all.deb" "$ROOT/tmp/uwsm.deb"
  install -m 0644 "$STAGE"/debs/sibylle_*_amd64.deb "$ROOT/tmp/sibylle.deb"   # un seul fichier attendu
  chown -R 0:0 "$ROOT/opt/omarchy/perso"
  "$REPO/iso/chroot-mount.sh" up "$ROOT"
  chroot "$ROOT" bash /tmp/iso-src/iso/provision.sh
  umount_all
  # Aucune trace de la machine d'origine ni du build.
  # LEAK_PATTERN : motif (regex étendue) à ne jamais retrouver dans l'image, par défaut l'utilisateur qui lance le build.
  if { grep -rIlE -e "${LEAK_PATTERN:-${SUDO_USER:-$USER}}" "$ROOT/etc/skel"; grep -rlaiE -e "${LEAK_PATTERN:-${SUDO_USER:-$USER}}" "$ROOT/opt/omarchy"; } 2>/dev/null | grep .; then
    echo "ERREUR : donnée personnelle dans l'image (fichiers ci-dessus)" >&2; exit 1
  fi
fi

# Animation Omint dans l'initrd du live : l'initrd = 3 archives cpio non compressées (microcode, firmware)
# puis l'archive principale en zstd ; seule la dernière est refaite, à partir d'une copie d'origine.
brand_initrd() {
  local lz=$TREE/casper/initrd.lz orig=$W/initrd.orig d=$W/initrd-main off th
  [[ -f $orig ]] || cp "$lz" "$orig"
  off=$(python3 -I - "$orig" <<'PY'
import sys
d = open(sys.argv[1], "rb").read(); i = 0
while True:
    while d[i] == 0: i += 1
    if d[i:i+6] != b"070701": break
    j = i
    while True:
        nsz = int(d[j+94:j+102], 16); fsz = int(d[j+54:j+62], 16)
        name = d[j+110:j+110+nsz-1]
        j += 110 + nsz; j = (j + 3) & ~3; j += fsz; j = (j + 3) & ~3
        if name == b"TRAILER!!!": break
    i = j
assert d[i:i+4] == bytes.fromhex("28b52ffd"), "archive principale non zstd"
print(i)
PY
)
  rm -rf "$d"; mkdir -p "$d"
  tail -c +$((off + 1)) "$orig" | zstd -dc | (cd "$d" && cpio -idm --quiet)
  th=$d/usr/share/plymouth/themes
  mkdir -p "$th/omint-logo"
  cp -r "$REPO/iso/branding/plymouth-omint-logo/." "$th/omint-logo/"
  for f in bullet entry lock capslock keyboard keymap-render; do cp "$th/mint-logo/$f.png" "$th/omint-logo/"; done
  ln -sfn /usr/share/plymouth/themes/omint-logo/omint-logo.plymouth "$th/default.plymouth"
  (cd "$d" && find . | cpio -o -H newc -R 0:0 --quiet | zstd -19 -T0 -q) >"$W/initrd-main.zst"
  head -c "$off" "$orig" >"$lz"; cat "$W/initrd-main.zst" >>"$lz"
  rm -rf "$d" "$W/initrd-main.zst"
}

if has pack; then
  umount_all
  brand_initrd
  chroot "$ROOT" dpkg-query -W --showformat='${Package}\t${Version}\n' >"$TREE/casper/filesystem.manifest"
  printf '%s' "$(du -sx --block-size=1 "$ROOT" | cut -f1)" >"$TREE/casper/filesystem.size"
  rm -f "$TREE/casper/filesystem.squashfs"
  mksquashfs "$ROOT" "$TREE/casper/filesystem.squashfs" -comp xz -b 131072 -noappend -no-progress
  # Noms et image des menus de démarrage.
  sed -i 's/Linux Mint 27 Cinnamon 64-bit/Omint 27 64-bit/g; s/Linux Mint/Omint/g' \
    "$TREE/boot/grub/grub.cfg" "$TREE/isolinux/live.cfg" "$TREE/isolinux/isolinux.cfg" "$TREE/isolinux/menu.cfg" 2>/dev/null || true
  install -m 0644 "$REPO/iso/branding/splash.png" "$TREE/isolinux/splash.png"
  (cd "$TREE" && find . -type f ! -name md5sum.txt ! -name boot.cat -print0 | sort -z | xargs -0 md5sum >md5sum.txt)
  [[ -f $W/isohdpfx.bin ]] || dd if="$ISO_IN" of="$W/isohdpfx.bin" bs=432 count=1 status=none
  rm -f "$OUT"
  xorriso -as mkisofs -r -V "$LABEL" -o "$OUT" -J -joliet-long -cache-inodes \
    -isohybrid-mbr "$W/isohdpfx.bin" -partition_offset 16 -c isolinux/boot.cat \
    -b isolinux/isolinux.bin -no-emul-boot -boot-load-size 4 -boot-info-table \
    -eltorito-alt-boot -e boot/grub/efi.img -no-emul-boot -isohybrid-gpt-basdat -isohybrid-apm-hfsplus "$TREE"
  (cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" >"$(basename "$OUT").sha256")
  ls -la "$OUT"
fi
