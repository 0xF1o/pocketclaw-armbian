#!/bin/bash
# Build the PocketClaw Armbian-hybrid image for KICKPI TANIX-C2.
# Run as root on Debian 13 (amd64 with qemu-user-static/binfmt, or arm64).
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

REPO=$(cd "$(dirname "$0")/.." && pwd)
ASSETS="$REPO/build/assets"
OVERLAY="$REPO/build/overlay"
VENDOR="$REPO/build/vendor"
OUT=${OUT:-"$REPO/out/pocketclaw-armbian13.img"}
WORK=${WORK:-/var/tmp/pocketclaw-build}
ROOT="$WORK/rootfs"
PART_SIZE=${PART_SIZE:-3584M}

if [ "$(id -u)" -ne 0 ]; then
    echo "build.sh must run as root (sudo)" >&2
    exit 1
fi

for c in debootstrap mke2fs e2fsck sfdisk losetup dtc tar sha256sum; do
    command -v "$c" >/dev/null || { echo "missing build tool: $c" >&2; exit 1; }
done
if [ "$(uname -m)" != "aarch64" ] && ! command -v qemu-aarch64-static >/dev/null; then
    echo "missing qemu-aarch64-static for arm64 chroot" >&2
    exit 1
fi

echo "== check assets"
(cd "$ASSETS" && sha256sum -c SHA256SUMS)
(cd "$VENDOR" && sha256sum -c SHA256SUMS)

echo "== debootstrap trixie arm64"
rm -rf "$WORK"
mkdir -p "$WORK" "$(dirname "$OUT")"
debootstrap --arch=arm64 --foreign --variant=minbase \
    --components=main,contrib,non-free-firmware \
    trixie "$ROOT" http://deb.debian.org/debian

if [ "$(uname -m)" != "aarch64" ]; then
    cp "$(command -v qemu-aarch64-static)" "$ROOT/usr/bin/qemu-aarch64-static"
fi

cleanup_mounts() {
    umount "$ROOT/dev/pts" 2>/dev/null || true
    umount "$ROOT/dev" 2>/dev/null || true
    umount "$ROOT/proc" 2>/dev/null || true
    umount "$ROOT/sys" 2>/dev/null || true
}
trap cleanup_mounts EXIT

mount --bind /dev "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
mount -t proc proc "$ROOT/proc"
mount -t sysfs sysfs "$ROOT/sys"
chroot "$ROOT" /debootstrap/debootstrap --second-stage

echo "== prepare chroot"
install -m 644 "$ASSETS/armbian.gpg" "$ROOT/usr/share/keyrings/armbian.gpg"
install -m 644 "$OVERLAY/etc/apt/sources.list" "$ROOT/etc/apt/sources.list"
rm -f "$ROOT/etc/resolv.conf"
printf 'nameserver 9.9.9.9\nnameserver 1.1.1.1\n' > "$ROOT/etc/resolv.conf"

dtc -q -I dts -O dtb -o "$WORK/tanix-c2-armbian.dtb" \
    "$ASSETS/sun50i-h618-kickpi-tanix-c2.dts"

rm -rf "$ROOT/tmp/pck"
mkdir -p "$ROOT/tmp/pck/overlay"
cp "$REPO/build/chroot-setup.sh" "$ROOT/tmp/pck/setup.sh"
cp "$WORK/tanix-c2-armbian.dtb" "$ROOT/tmp/pck/tanix-c2-armbian.dtb"
cp "$VENDOR"/*.deb "$ROOT/tmp/pck/"
cp -a "$OVERLAY/." "$ROOT/tmp/pck/overlay/"

echo "== run chroot setup"
chroot "$ROOT" /usr/bin/env -i HOME=/root \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    DEBIAN_FRONTEND=noninteractive \
    /bin/bash /tmp/pck/setup.sh

echo "== cleanup chroot"
rm -rf "$ROOT/tmp/pck" "$ROOT/usr/bin/qemu-aarch64-static"
find "$ROOT/tmp" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
cleanup_mounts
trap - EXIT

echo "== ext4 partition image"
PART="$WORK/part.img"
rm -f "$PART"
truncate -s "$PART_SIZE" "$PART"
# Match features readable by the original U-Boot 2025.07 ext4 driver:
# e2fsprogs 1.47 defaults (orphan_file, metadata_csum_seed) are not supported.
mke2fs -q -t ext4 -O ^orphan_file,^metadata_csum_seed \
    -d "$ROOT" -L pckroot -m 1 "$PART"
e2fsck -fn "$PART" >/dev/null

echo "== assemble disk image"
STARTSEC=8192
PARTSEC=$(( $(stat -c%s "$PART") / 512 ))
TOTSEC=$(( STARTSEC + PARTSEC ))
rm -f "$OUT" "$OUT.sha256"
truncate -s $(( TOTSEC * 512 )) "$OUT"
dd if="$ASSETS/boot-gap.bin" of="$OUT" bs=512 count="$STARTSEC" conv=notrunc status=none
sfdisk -q --force --no-reread "$OUT" <<SFDISK_EOF
label: dos
label-id: 0xd7b360a8
unit: sectors
sector-size: 512
start=$STARTSEC, size=$PARTSEC, type=83
SFDISK_EOF
dd if="$PART" of="$OUT" bs=1M seek=4 conv=notrunc status=none
rm -f "$PART"
(cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256")

if [ "${KEEP_WORK:-0}" != "1" ]; then
    rm -rf "$WORK"
fi
echo "== built $OUT"
cat "$OUT.sha256"
