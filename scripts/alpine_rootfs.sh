#!/bin/sh -e

export CHROOT=${CHROOT=$(pwd)/rootfs}
export HOST_NAME=${HOST_NAME=UZ801}
export ROOT_PASSWORD=${ROOT_PASSWORD=password}
export RELEASE=${RELEASE=v3.25}
export MIRROR=${MIRROR=http://dl-cdn.alpinelinux.org/alpine}
export APK_STATIC_URL=https://gitlab.alpinelinux.org/api/v4/projects/5/packages/generic/v3.0.6/x86_64/apk.static
export PREBUILT=${PREBUILT=$(pwd)/prebuilt/uz801}

rm -rf ${CHROOT}

mkdir -p ${CHROOT}/etc/apk
cat << EOF >  ${CHROOT}/etc/apk/repositories
${MIRROR}/${RELEASE}/main
${MIRROR}/${RELEASE}/community
EOF

cp /etc/resolv.conf ${CHROOT}/etc/

mkdir -p ${CHROOT}/usr/bin
cp $(which qemu-aarch64-static) ${CHROOT}/usr/bin

[ -e apk.static ] || wget ${APK_STATIC_URL}; chmod a+x apk.static

./apk.static add -p ${CHROOT} --initdb -U --arch aarch64 --allow-untrusted alpine-base

# install apps (pure Alpine, no modemmanager, no pmos; use BusyBox ntpd to save RAM)
chroot ${CHROOT} ash -l -c "
set -e
apk add \
    dbus \
    e2fsprogs-extra \
    eudev \
    gadget-tool \
    iptables \
    musl-locales \
    musl-locales-lang \
    openssh \
    openrc \
    shadow \
    tzdata \
    udev-init-scripts \
    udev-init-scripts-openrc \
    util-linux-misc \
    wireless-regdb \
    iw

# setup timezone (China / Asia/Shanghai)
cp /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
echo 'Asia/Shanghai' > /etc/timezone

# setup fstab for rootfs (ro boot -> fsck -> remount rw; tmpfs for /tmp and /var/log)
cat << 'FSTAB' > /etc/fstab
PARTUUID=a7ab80e8-e9d1-e8cd-f157-93f69b1d141e	/	ext4	defaults,noatime,errors=remount-ro	0 1
tmpfs	/tmp	tmpfs	nosuid,nodev,mode=1777,size=32M	0 0
tmpfs	/var/log	tmpfs	nosuid,nodev,noexec,mode=0755,size=16M	0 0
FSTAB
"

# extract NetworkManager from previous alpine version (v3.20)
scripts/extract_networkmanager.sh

# setup alpine
chroot ${CHROOT} ash -l -c "
set -e
# set root password
echo 'root:${ROOT_PASSWORD}' | chpasswd

# create dnsmasq user used by chrooted NetworkManager
addgroup -S dnsmasq
adduser -S -D -H -h /dev/null -s /sbin/nologin -G dnsmasq -g dnsmasq dnsmasq

# sync system files to /usr/local/etc (for chrooted NetworkManager)
mkdir -p /usr/local/etc
ln /etc/group    /usr/local/etc
ln /etc/passwd   /usr/local/etc
ln /etc/hostname /usr/local/etc

ln -sf /usr/local/etc/resolv.conf /etc

# add symlinks for chrooted NetworkManager tools
for a in nm-online nmcli nmtui nmtui-connect nmtui-edit nmtui-hostname; do
    ln -s /usr/local/bin/chroot.sh /usr/bin/\${a};
done

rc-update add devfs sysinit
rc-update add dmesg sysinit
rc-update add udev sysinit
rc-update add udev-trigger sysinit
rc-update add udev-settle sysinit
rc-update add udev-postmount default
rc-update add hwclock boot
rc-update add fsck boot
rc-update add root boot
rc-update add localmount boot
rc-update add modules boot
rc-update add sysctl boot
rc-update add hostname boot
rc-update add bootmisc boot
rc-update add mount-ro shutdown
rc-update add killprocs shutdown
rc-update add savecache shutdown
rc-update add sshd default
rc-update add ntpd default
rc-update add networkmanager default
rc-update add wpa_supplicant default
rc-update add local default
"

# configure BusyBox ntpd with China NTP pools
mkdir -p ${CHROOT}/etc/conf.d
cat << 'EOF' > ${CHROOT}/etc/conf.d/ntpd
NTPD_OPTS="-N -p ntp.aliyun.com -p ntp.tencent.com -p cn.pool.ntp.org"
EOF

# ignore clock skew on batteryless RTC during boot e2fsck
cat << 'EOF' > ${CHROOT}/etc/e2fsck.conf
[options]
broken_system_clock = true
EOF

# headless auto-repair fsck policy (never abort into an unreachable emergency shell)
cat << 'EOF' > ${CHROOT}/etc/conf.d/fsck
fsck_args="-A -y"
fsck_on_battery="YES"
fsck_shutdown="NO"
fsck_abort_on_errors="NO"
EOF

# SSH configuration: PermitRootLogin yes & allow locale env forwarding
mkdir -p ${CHROOT}/etc/ssh
cat << EOF > ${CHROOT}/etc/ssh/sshd_config
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
AcceptEnv LANG LC_* LANGUAGE
EOF

# Pre-generate SSH host keys on the build host
ssh-keygen -t rsa -b 2048 -f ${CHROOT}/etc/ssh/ssh_host_rsa_key -N ""
ssh-keygen -t ecdsa -b 256 -f ${CHROOT}/etc/ssh/ssh_host_ecdsa_key -N ""
ssh-keygen -t ed25519 -f ${CHROOT}/etc/ssh/ssh_host_ed25519_key -N ""

# add udev rules
cat << EOF > ${CHROOT}/etc/udev/rules.d/10-udc.rules
ACTION=="add", SUBSYSTEM=="udc", RUN+="/sbin/modprobe libcomposite", RUN+="/usr/local/bin/setup_ncm_gadget.sh"
EOF

cat << EOF > ${CHROOT}/etc/udev/rules.d/99-nm-usb0.rules
SUBSYSTEM=="net", ACTION=="add|change|move", ENV{DEVTYPE}=="gadget", ENV{NM_UNMANAGED}="0"
EOF

# enable autologin on console
sed -i '/^tty/ s/^/#/' ${CHROOT}/etc/inittab
echo 'ttyMSM0::respawn:/bin/sh' >> ${CHROOT}/etc/inittab

echo ${HOST_NAME} > ${CHROOT}/etc/hostname
sed -i "/localhost/ s/$/ ${HOST_NAME}/" ${CHROOT}/etc/hosts

# setup NetworkManager (only usb and hotspot, no lte)
mkdir -p ${CHROOT}/usr/local/etc/NetworkManager/system-connections
cp configs/hotspot.nmconnection configs/usb.nmconnection ${CHROOT}/usr/local/etc/NetworkManager/system-connections
chmod 0600 ${CHROOT}/usr/local/etc/NetworkManager/system-connections/*
ln -s ../usr/local/etc/NetworkManager ${CHROOT}/etc/NetworkManager

# copy kernel modules (prefer freshly built kernel modules, fallback to prebuilt)
MOD_SRC=${MOD_SRC:-$(pwd)/build/kernel_modules/lib/modules}
[ -d "${MOD_SRC}" ] || MOD_SRC=${PREBUILT}/lib/modules
rm -rf ${CHROOT}/lib/modules
cp -a "${MOD_SRC}" ${CHROOT}/lib/

# copy only WiFi firmware (skip unused GPU/video firmware)
rm -rf ${CHROOT}/lib/firmware
mkdir -p ${CHROOT}/lib/firmware/wlan/prima
cp -a ${PREBUILT}/lib/firmware/wcnss.* ${CHROOT}/lib/firmware/
cp -a ${PREBUILT}/lib/firmware/wlan/prima/WCNSS_qcom_wlan_nv.bin ${CHROOT}/lib/firmware/wlan/prima/

# WiFi module auto-load
mkdir -p ${CHROOT}/etc/modules-load.d
echo "qcom_wcnss_pil" > ${CHROOT}/etc/modules-load.d/wcnss.conf

# Chinese UTF-8 locale environment & MOTD
mkdir -p ${CHROOT}/etc/profile.d
cat << 'EOF' > ${CHROOT}/etc/profile.d/locale.sh
export LANG=zh_CN.UTF-8
export LC_ALL=zh_CN.UTF-8
export LANGUAGE=zh_CN:zh
EOF
chmod +x ${CHROOT}/etc/profile.d/locale.sh
cat << 'EOF' > ${CHROOT}/etc/environment
LANG=zh_CN.UTF-8
LC_ALL=zh_CN.UTF-8
LANGUAGE=zh_CN:zh
EOF
cat << 'EOF' > ${CHROOT}/etc/motd
 █████╗ ██╗     ██████╗ ██╗███╗   ██╗███████╗
██╔══██╗██║     ██╔══██╗██║████╗  ██║██╔════╝
███████║██║     ██████╔╝██║██╔██╗ ██║█████╗  
██╔══██║██║     ██╔═══╝ ██║██║╚██╗██║██╔══╝  
██║  ██║███████╗██║     ██║██║ ╚████║███████╗
╚═╝  ╚═╝╚══════╝╚═╝     ╚═╝╚═╝  ╚═══╝╚══════╝
Welcome to Alpine Linux!
EOF

# Support `reboot bootloader` / `reboot recovery` via LINUX_REBOOT_CMD_RESTART2 + qcom-pon
aarch64-linux-gnu-gcc -static -Os -x c - -o ${CHROOT}/usr/sbin/reboot-mode << 'EOF'
#include <linux/reboot.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 2 || !argv[1][0]) {
        fprintf(stderr, "Usage: %s <mode>\n", argv[0]);
        return 1;
    }
    sync();
    syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2,
            LINUX_REBOOT_CMD_RESTART2, argv[1]);
    perror("reboot");
    return 1;
}
EOF
${CHROOT}/usr/bin/qemu-aarch64-static ${CHROOT}/usr/sbin/reboot-mode >/dev/null 2>&1 && exit 1 || true
rm -f ${CHROOT}/sbin/reboot
cat << 'EOF' > ${CHROOT}/sbin/reboot
#!/bin/sh
case "${1:-}" in
    ""|-*)
        exec /bin/busybox reboot "$@"
        ;;
    *)
        sync
        sync
        mount -o remount,ro / 2>/dev/null || true
        exec /usr/sbin/reboot-mode "$1"
        ;;
esac
EOF
chmod +x ${CHROOT}/sbin/reboot

# first boot auto-resize rootfs (resolve real block device even if /proc/mounts says /dev/root)
mkdir -p ${CHROOT}/etc/local.d
cat << 'EOF' > ${CHROOT}/etc/local.d/resize-rootfs.start
#!/bin/sh
[ -f /etc/.rootfs_resized ] && exit 0
rootdev=""
if command -v findfs >/dev/null 2>&1; then
    rootdev=$(findfs PARTUUID=a7ab80e8-e9d1-e8cd-f157-93f69b1d141e 2>/dev/null || true)
fi
if [ -z "$rootdev" ] || [ ! -b "$rootdev" ]; then
    majmin=$(mountpoint -d / 2>/dev/null || true)
    devname=$(sed -n 's/^DEVNAME=//p' "/sys/dev/block/${majmin}/uevent" 2>/dev/null || true)
    [ -n "$devname" ] && rootdev="/dev/$devname"
fi
if [ -n "$rootdev" ] && [ -b "$rootdev" ]; then
    resize2fs "$rootdev" && touch /etc/.rootfs_resized
fi
EOF
chmod +x ${CHROOT}/etc/local.d/resize-rootfs.start

# CPU frequency scaling: full unlocked range (200MHz..1.94GHz) with schedutil
cat << 'EOF' > ${CHROOT}/etc/local.d/cpufreq.start
#!/bin/sh
POLICY="/sys/devices/system/cpu/cpufreq/policy0"
if [ -d "$POLICY" ]; then
    if grep -qw schedutil "$POLICY/scaling_available_governors" 2>/dev/null; then
        echo schedutil > "$POLICY/scaling_governor"
    elif grep -qw ondemand "$POLICY/scaling_available_governors" 2>/dev/null; then
        echo ondemand > "$POLICY/scaling_governor"
    fi
    [ -r "$POLICY/cpuinfo_min_freq" ] && cat "$POLICY/cpuinfo_min_freq" > "$POLICY/scaling_min_freq"
    [ -r "$POLICY/cpuinfo_max_freq" ] && cat "$POLICY/cpuinfo_max_freq" > "$POLICY/scaling_max_freq"
fi
EOF
chmod +x ${CHROOT}/etc/local.d/cpufreq.start

# Status LEDs (Scheme A): Red=heartbeat, Green=wlan0, Blue=usb0
cat << 'EOF' > ${CHROOT}/etc/local.d/leds.start
#!/bin/sh
set_netdev_led() {
    pattern="$1"
    iface="$2"
    for led in /sys/class/leds/${pattern}; do
        [ -d "$led" ] || continue
        echo netdev > "$led/trigger" 2>/dev/null || continue
        echo "$iface" > "$led/device_name"
        echo 1 > "$led/link"
        echo 1 > "$led/rx"
        echo 1 > "$led/tx"
    done
}

for led in /sys/class/leds/red:*; do
    [ -d "$led" ] || continue
    echo heartbeat > "$led/trigger" 2>/dev/null || true
done

set_netdev_led "green:*" "wlan0"
set_netdev_led "blue:*" "usb0"
EOF
chmod +x ${CHROOT}/etc/local.d/leds.start

# ZRAM swap (256MB) & VM tuning
mkdir -p ${CHROOT}/etc/sysctl.d
cat << 'EOF' > ${CHROOT}/etc/sysctl.d/99-zram.conf
vm.swappiness = 100
vm.page-cluster = 0
EOF

cat << 'EOF' > ${CHROOT}/etc/local.d/zram.start
#!/bin/sh
ZRAM_DEV="/dev/zram0"
ZRAM_BYTES=$((256 * 1024 * 1024))

if [ ! -b "$ZRAM_DEV" ]; then
    modprobe zram num_devices=1 2>/dev/null || true
fi

[ -b "$ZRAM_DEV" ] || exit 0

if grep -q "^${ZRAM_DEV} " /proc/swaps 2>/dev/null; then
    exit 0
fi

echo 1 > /sys/block/zram0/reset 2>/dev/null || true

for algo in lz4 zstd; do
    if grep -qw "$algo" /sys/block/zram0/comp_algorithm 2>/dev/null; then
        echo "$algo" > /sys/block/zram0/comp_algorithm 2>/dev/null && break
    fi
done

echo "$ZRAM_BYTES" > /sys/block/zram0/disksize
mkswap "$ZRAM_DEV" >/dev/null
swapon -p 100 "$ZRAM_DEV" 2>/dev/null || swapon "$ZRAM_DEV"
EOF
chmod +x ${CHROOT}/etc/local.d/zram.start

# copy gadget-tool templates and NCM gadget script
cp -a configs/templates ${CHROOT}/etc/gt
cp scripts/setup_ncm_gadget.sh ${CHROOT}/usr/local/bin

# clean apk cache to save space
rm -rf ${CHROOT}/var/cache/apk/*

# backup rootfs
rm -f alpine_rootfs.tgz
tar cpzf alpine_rootfs.tgz \
    --exclude="root/*" \
    --exclude="newroot" \
    --exclude="usr/bin/qemu-aarch64-static" \
    -C rootfs .
