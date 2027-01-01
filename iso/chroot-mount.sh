#!/bin/bash
# Monte (up) ou démonte (down) /proc /sys /dev dans le chroot de l'ISO. Usage : chroot-mount.sh up|down ROOTFS
set -euo pipefail
r=${2:?ROOTFS}
case $1 in
  up)
    # rslave : sans lui, le umount -R de « down » démonte aussi /sys/fs/cgroup, /dev/pts… de la machine hôte.
    mountpoint -q "$r/proc" || mount -t proc proc "$r/proc"
    mountpoint -q "$r/sys" || { mount --rbind /sys "$r/sys"; mount --make-rslave "$r/sys"; }
    mountpoint -q "$r/dev" || { mount --rbind /dev "$r/dev"; mount --make-rslave "$r/dev"; }
    rm -f "$r/etc/resolv.conf"; cp -L /etc/resolv.conf "$r/etc/resolv.conf" ;;
  down)
    for m in dev sys proc; do umount -R "$r/$m" 2>/dev/null || umount -l "$r/$m" || true; done
    rm -f "$r/etc/resolv.conf"; ln -s ../run/systemd/resolve/stub-resolv.conf "$r/etc/resolv.conf" ;;
esac
