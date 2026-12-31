#!/bin/bash
# Verify a built PocketClaw Armbian-hybrid image.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
REPO=$(cd "$(dirname "$0")/.." && pwd)
IMG=${1:-"$REPO/out/pocketclaw-armbian13.img"}
ASSETS="$REPO/build/assets"

[ -f "$IMG" ] || { echo "missing image: $IMG" >&2; exit 1; }
if [ "$(id -u)" -ne 0 ]; then
    echo "verify.sh must run as root (loop mount/e2fsck)" >&2
    exit 1
fi

echo "== layout"
sfdisk -l "$IMG"
sfdisk --verify "$IMG"

echo "== boot gap (sectors 1..8191)"
GOT=$(dd if="$IMG" bs=512 skip=1 count=8191 status=none | sha256sum | awk '{print $1}')
WANT=$(dd if="$ASSETS/boot-gap.bin" bs=512 skip=1 count=8191 status=none | sha256sum | awk '{print $1}')
echo "$GOT  (expected $WANT)"
[ "$GOT" = "$WANT" ]

LOOP=$(losetup -f --show -o $((8192*512)) "$IMG")
MNT=$(mktemp -d)
cleanup() { umount "$MNT" 2>/dev/null || true; losetup -d "$LOOP" 2>/dev/null || true; rmdir "$MNT" 2>/dev/null || true; }
trap cleanup EXIT

echo "== filesystem"
e2fsck -fn "$LOOP" | tail -3
mount -o ro "$LOOP" "$MNT"

echo "== files"
test -f "$MNT/boot/vmlinuz-"*"-current-sunxi64"
test -f "$MNT/boot/initrd.img-"*"-current-sunxi64"
grep -q 'current-sunxi64' "$MNT/boot/extlinux/extlinux.conf"
grep -q '/boot/pck-dtb/tanix-c2-armbian.dtb' "$MNT/boot/extlinux/extlinux.conf"
cmp -s <(dtc -q -I dts -O dtb "$ASSETS/sun50i-h618-kickpi-tanix-c2.dts") \
       "$MNT/boot/pck-dtb/tanix-c2-armbian.dtb"
echo "DTB matches source"

echo "== first-boot state"
! ls "$MNT"/etc/ssh/ssh_host_* >/dev/null 2>&1 || { echo "SSH host keys present in image" >&2; exit 1; }
[ ! -s "$MNT/etc/machine-id" ]
[ ! -e "$MNT/var/lib/pck-growfs.done" ]
grep -q '^ssid=pocketclaw$' "$MNT/etc/hostapd/hostapd.conf"
[ -L "$MNT/etc/systemd/system/sshd-keygen.service" ]
[ -f "$MNT/etc/systemd/system/pck-ssh-keygen.service" ]
test -L "$MNT/etc/systemd/system/ssh.service.wants/pck-ssh-keygen.service"
test -f "$MNT/etc/apt/sources.list.d/armbian.list"
test -f "$MNT/usr/share/keyrings/armbian.gpg"

echo "== graphics / audio / time / console"
test -e "$MNT/usr/lib/aarch64-linux-gnu/libEGL.so.1"
test -e "$MNT/usr/lib/aarch64-linux-gnu/libEGL_mesa.so.0"
test -e "$MNT/usr/lib/aarch64-linux-gnu/libGLESv2.so.2"
test -e "$MNT/usr/lib/aarch64-linux-gnu/dri/panfrost_dri.so"
test -x "$MNT/usr/bin/aplay"
test -f "$MNT/usr/lib/systemd/system/systemd-timesyncd.service"
test -x "$MNT/usr/bin/setupcon"
test -x "$MNT/usr/bin/loadkeys"
test -f "$MNT/etc/default/keyboard"
grep -q '^XKBLAYOUT="de"' "$MNT/etc/default/keyboard"
test -f "$MNT/etc/default/console-setup"
test -u "$MNT/usr/bin/ping"
grep -q 'cma=256M' "$MNT/boot/extlinux/extlinux.conf"
grep -q 'video=HDMI-A-1:1920x1080@60' "$MNT/boot/extlinux/extlinux.conf"
for g in audio video render input plugdev; do
    grep -q "^$g:.*pocketclaw" "$MNT/etc/group" || {
        echo "pocketclaw missing from group: $g" >&2
        exit 1
    }
done

echo "== kernel / DKMS"
KVER=$(basename "$(ls -1 "$MNT"/boot/vmlinuz-*-current-sunxi64 | tail -1)" | sed 's/^vmlinuz-//')
echo "kernel: $KVER"
for m in skw_sdio_lite swt6621s_wifi skwbt; do
    ls "$MNT/lib/modules/$KVER/updates/dkms/$m.ko" >/dev/null
done
echo "DKMS modules present for $KVER"

echo "VERIFY OK"
