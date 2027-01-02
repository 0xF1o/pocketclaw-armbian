# PocketClaw — Armbian hybrid image for KICKPI TANIX-C2

![Tux the penguin sitting on a PocketClaw device](docs/hero.png)

Bootable Debian 13 (trixie) image for the openKylin PocketClaw (KICKPI TANIX-C2,
Allwinner H618) built on Armbian's `sunxi64` kernel, with WiFi AP, Ethernet,
HDMI/GPU, Bluetooth and delayed-load SWT6621S WiFi/BT DKMS modules.

## Disclaimer

This is an **experimental** community-built distribution image, provided
**as-is**, without warranty of any kind, express or implied. It may contain
bugs, brick or damage your device, corrupt data, overheat components, or fail
to boot. Use it entirely **at your own risk**. The authors and maintainers
accept no liability for any damage, data loss, or other consequences resulting
from its use. This project is not affiliated with or endorsed by openKylin,
KICKPI, Armbian, or Allwinner. Always back up your data and double-check the
target device before flashing.

## Image contents

- Debian 13 trixie arm64 rootfs
- Armbian `linux-image/headers/dtbs-current-sunxi64` (latest from
  `apt.armbian.com`) + custom TANIX-C2 DTB
- Original 4 MiB SPL + U-Boot boot gap (from the PocketClaw card)
- `/boot/extlinux/extlinux.conf`; kernel upgrades update it automatically
- Ethernet via `sun50i-h616-internal-emac` + AC300 EPHY (interface name `end0`,
  DHCP on any `Type=ether`)
- WiFi AP: SSID `pocketclaw`, WPA2 passphrase `pocketclaw`, static
  `192.168.4.1/24`, dnsmasq DHCP/DNS + nftables NAT on `end0`
- SWT6621S WiFi/BT: out-of-tree DKMS source (AP-SME fixed), firmware, blacklist
  + 20 s delayed-load timer
- SSH: user `pocketclaw` / `pocketclaw` (sudo), root locked; host keys and
  `/etc/machine-id` are **not** baked into the image — generated on first boot
- Time sync: `systemd-timesyncd` enabled so `apt` works on first boot
- Console: German keyboard layout (`XKBLAYOUT="de"`, `console-setup`), fixed
  8x16 font via `console-setup`; user in `audio,video,render,input,plugdev`
- Graphics/audio userspace: Mesa EGL/GLES (`libegl1`, `libegl-mesa0`,
  `libgles2`, `libgl1-mesa-dri`, Panfrost) and `alsa-utils`
- Boot args: `cma=256M` (64 MiB default CMA breaks GBM/dumb buffers at 4K) and
  `video=HDMI-A-1:1920x1080@60` (drop `video=` for 4K); `ping` is setuid since
  `mke2fs -d` does not preserve file capabilities
- First-boot growfs to fill the SD card
- Legacy Debian-kernel fallback and debug/diagnostic hooks were removed

## Repository layout

```
build/
  build.sh                 host orchestration: debootstrap + chroot + ext4 image
  chroot-setup.sh          rootfs setup inside arm64 trixie chroot
  verify.sh                offline image verification
  assets/
    boot-gap.bin           original 4 MiB SPL + U-Boot (do not lose)
    sun50i-h618-kickpi-tanix-c2.dts   TANIX-C2 DTB source (Armbian 6.18)
    armbian.gpg            Armbian apt repo signing key
  overlay/                 config files copied into the rootfs
  vendor/                  swt6621s firmware + DKMS .debs (AP-SME fixed)
```

Images are git-ignored; build output goes to `out/pocketclaw-armbian13.img`
(+ `.sha256`).

## Build

Requirements (Debian 13 host, root/sudo):

```sh
sudo apt-get install debootstrap qemu-user-static binfmt-support \
    e2fsprogs util-linux fdisk device-tree-compiler ca-certificates
```

qemu-user-static binfmt must be registered for aarch64
(`/proc/sys/fs/binfmt_misc/qemu-aarch64`). Then:

```sh
sudo ./build/build.sh
sudo ./build/verify.sh
```

Useful environment overrides: `OUT=...`, `WORK=...`, `PART_SIZE=3584M`.

## Flash

```sh
sha256sum -c out/pocketclaw-armbian13.img.sha256
sudo dd if=out/pocketclaw-armbian13.img of=/dev/sdX bs=4M conv=fsync status=progress
```

The image is a whole-disk image: MBR + 4 MiB boot gap + ext4 partition starting
at sector 8192 (label `pckroot`). Do not flash the partition separately.

## First boot / access

- HDMI console and serial `ttyS0` @ 115200 (`console=tty0 console=ttyS0,115200`).
- WiFi AP `pocketclaw` (WPA2 `pocketclaw`); board at `192.168.4.1`.
- SSH `pocketclaw@192.168.4.1` (password `pocketclaw`); host keys/machine-id generated
  on first boot by `pck-ssh-keygen.service`.
- Ethernet: plug cable, gets DHCP (`end0`); acts as uplink for the AP.
- Root filesystem grows to fill the card on first boot via `pck-growfs.service`.
- **Recommended:** once network access is available, install the latest updates
  and reboot:
  ```sh
  sudo apt update && sudo apt upgrade
  sudo reboot
  ```
  This upgrades the Armbian kernel/headers/DTBs and rebuilds the SWT6621S DKMS modules.
- Keyboard layout: edit `/etc/default/keyboard` (`XKBLAYOUT="de"`) and run
  `sudo setupcon`, or change it in `/etc/default/keyboard` and reboot.

## Notes

- The boot gap is board-specific: it embeds Allwinner SPL + U-Boot 2025.07 with
  the TANIX-C2 DRAM config. Keep `build/assets/boot-gap.bin` backed up.
- U-Boot 2025.07 cannot read ext4 `orphan_file`/`metadata_csum_seed`; `mke2fs`
  disables those features in `build.sh`.
- Armbian kernel packages are updated via `apt`; `apt.armbian.com` is configured
  in the image and the kernel postinst hook rewrites extlinux.conf.

## Links

- https://moark.com/docs/pocketclaw/
  Not much technical information there.
  Also no recovery Image.
- https://www.openkylin.top/
  Its even printed on the device but it has no image that works.
- https://www.kickpi.com/
  Board vendor. Provides some old images on a publicly writeable onedrive folder...
- https://armbian.com/
  Knight in shining armour who saved me from this nightmare!
  
