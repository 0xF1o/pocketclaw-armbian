#!/bin/bash
# Runs inside the arm64 Debian trixie chroot (qemu binfmt on x86 host).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
P=/tmp/pck

echo "[chroot] base packages"
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates curl systemd-sysv systemd-resolved initramfs-tools udev kmod \
    openssh-server sudo iproute2 iputils-ping linux-base \
    locales tzdata less nano \
    dkms build-essential bluez wpasupplicant iw rfkill \
    cloud-guest-utils e2fsprogs fdisk hostapd dnsmasq-base nftables \
    libegl1 libegl-mesa0 libgles2 libgl1-mesa-dri alsa-utils \
    systemd-timesyncd console-setup

echo "[chroot] overlay (adds Armbian apt repo)"
tar -C "$P/overlay" --no-same-owner -cf /tmp/pck-overlay.tar .
tar -C / --no-same-owner -xf /tmp/pck-overlay.tar
rm -f /tmp/pck-overlay.tar
chmod 600 /etc/hostapd/hostapd.conf
chmod 755 /etc/nftables.conf /usr/local/sbin/pck-growfs /etc/kernel/postinst.d/zz-pck-extlinux

# mke2fs -d does not copy file capabilities (security.capability xattrs),
# so Debian's cap_net_raw ping would be unusable; use setuid instead.
chmod u+s /usr/bin/ping

echo "[chroot] Armbian kernel"
apt-get update
apt-get install -y --no-install-recommends linux-headers-current-sunxi64 linux-dtb-current-sunxi64
apt-get install -y --no-install-recommends linux-image-current-sunxi64

echo "[chroot] custom DTB"
mkdir -p /boot/pck-dtb
install -m 644 "$P/tanix-c2-armbian.dtb" /boot/pck-dtb/tanix-c2-armbian.dtb

echo "[chroot] vendor SWT6621S firmware + DKMS"
dpkg -i "$P/swt6621s-firmware_1.1.0_all.deb"
dpkg -i "$P/swt6621s-dkms_1.1.0_all.deb"
dkms status

echo "[chroot] identity / locale"
ln -sf /usr/share/zoneinfo/Europe/Berlin /etc/localtime
locale-gen
update-locale LANG=en_US.UTF-8
usermod -s /usr/sbin/nologin root
passwd -l root >/dev/null
for g in audio video render input plugdev; do
    getent group "$g" >/dev/null || groupadd "$g"
done
id -u pocketclaw >/dev/null 2>&1 || useradd -m -s /bin/bash pocketclaw
echo 'pocketclaw:pocketclaw' | chpasswd
usermod -aG sudo,audio,video,render,input,plugdev pocketclaw

echo "[chroot] services"
systemctl enable ssh
systemctl enable systemd-networkd systemd-resolved systemd-timesyncd
systemctl enable console-setup keyboard-setup
systemctl enable bluetooth hostapd pck-dnsmasq nftables pck-growfs pck-ssh-keygen swt6621s-wifi.timer
rm -f /etc/systemd/system/ssh.service.wants/sshd-keygen.service \
      /etc/systemd/system/sshd.service.wants/sshd-keygen.service \
      /etc/systemd/system/sshd@.service.wants/sshd-keygen.service \
      /etc/systemd/system/ssh.socket.wants/sshd-keygen.service
ln -sf /dev/null /etc/systemd/system/sshd-keygen.service

rm -f /etc/resolv.conf
ln -s ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

echo "[chroot] extlinux"
KV=$(ls -1 /boot/vmlinuz-*-current-sunxi64 | sed 's|.*/vmlinuz-||' | sort -V | tail -n 1)
mkdir -p /boot/extlinux
/etc/kernel/postinst.d/zz-pck-extlinux "$KV"
cat /boot/extlinux/extlinux.conf

echo "[chroot] first-boot cleanup"
rm -f /etc/ssh/ssh_host_*
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id /var/lib/systemd/random-seed /var/lib/pck-growfs.done
apt-get clean
rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb
find /tmp -mindepth 1 -maxdepth 1 ! -name pck -exec rm -rf {} +
echo "[chroot] done"
