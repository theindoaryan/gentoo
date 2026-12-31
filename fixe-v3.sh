#!/usr/bin/env bash
# Gentoo musl/OpenRC installer: Dell Latitude 5521 (i7-11850H, AX210, NVMe)
# Stack: musl + BusyBox userland + mdevd + libudev-zero + Hyprland
# Run as root from the Gentoo minimal ISO, booted in UEFI mode, Secure Boot OFF.
#   bash fixe-v3.sh            fresh install (interactive disk selection)
#   bash fixe-v3.sh --resume   continue after a failure
#   DISK=/dev/nvme0n1 overrides interactive disk selection.
set -Eeuo pipefail

KVER=7.3.11
DISK=${DISK:-}
MNT=/mnt/gentoo
MIRROR=https://distfiles.gentoo.org/releases/amd64/autobuilds
ENVF=/root/install.env
SELF=$(readlink -f "$0")

say() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
trap 'printf "\nFailed at line %s. Fix it, then rerun with --resume\n" "$LINENO" >&2' ERR
part() { [[ $DISK == *[0-9] ]] && echo "${DISK}p$1" || echo "${DISK}$1"; }

# ---------------------------------------------------------------- kernel config
kernel_config() {   # run inside the kernel source tree
  local c=./scripts/config s
  make x86_64_defconfig
  # strip vendors and features this laptop does not have
  for s in $(sed -n 's/^CONFIG_\(NET_VENDOR_[A-Z0-9_]*\)=y/\1/p;s/^CONFIG_\(WLAN_VENDOR_[A-Z0-9_]*\)=y/\1/p' .config); do
    case $s in NET_VENDOR_INTEL|WLAN_VENDOR_INTEL) ;; *) $c -d "$s" ;; esac
  done
  for s in CPU_SUP_AMD CPU_SUP_HYGON CPU_SUP_CENTAUR CPU_SUP_ZHAOXIN AMD_IOMMU \
           X86_MCE_AMD IA32_EMULATION PCCARD MACINTOSH_DRIVERS \
           ATA FIREWIRE INFINIBAND HAMRADIO CAN NFS_FS DEBUG_KERNEL \
           X86_DECODER_SELFTEST VIRTUALIZATION HYPERVISOR_GUEST AGP_AMD64 \
           E100 E1000 IGB IXGBE; do $c -d $s; done
  # built in: everything needed to mount root and show a console (no initramfs)
  for s in SMP EFI EFI_STUB EFI_PARTITION BLK_DEV_NVME VMD EXT4_FS VFAT_FS \
           NLS_CODEPAGE_437 NLS_ISO8859_1 DEVTMPFS DEVTMPFS_MOUNT TMPFS \
           MODULES MODULE_UNLOAD UEVENT_HELPER NET UNIX INET IPV6 PACKET \
           SYSFB_SIMPLEFB DRM DRM_SIMPLEDRM DRM_FBDEV_EMULATION FRAMEBUFFER_CONSOLE \
           MICROCODE CPU_SUP_INTEL X86_INTEL_PSTATE CPU_FREQ_DEFAULT_GOV_SCHEDUTIL \
           INTEL_IDLE INTEL_IOMMU PREEMPT HZ_1000 NO_HZ_IDLE HIGH_RES_TIMERS \
           PCI PCI_MSI PCIEPORTBUS HOTPLUG_PCI HOTPLUG_PCI_PCIE PCIEASPM \
           ACPI ACPI_AC ACPI_BATTERY ACPI_BUTTON ACPI_VIDEO ACPI_WMI \
           INPUT_EVDEV SECCOMP CGROUPS EPOLL FHANDLE INOTIFY_USER \
           MEMFD_CREATE FUTEX PM SUSPEND CMDLINE_BOOL; do $c -e $s; done
  # modules: loaded from the root filesystem, where their firmware lives
  for s in DRM_I915 \
           E1000E CFG80211 MAC80211 IWLWIFI IWLMVM RFKILL \
           BT BT_HCIBTUSB BT_INTEL BT_RFCOMM BT_HIDP \
           USB_XHCI_HCD USB_XHCI_PCI USB_STORAGE USB_UAS USB_HID HID_GENERIC \
           HID_MULTITOUCH I2C I2C_HID_ACPI I2C_DESIGNWARE_CORE I2C_DESIGNWARE_PLATFORM \
           I2C_I801 MFD_INTEL_LPSS_PCI PINCTRL_TIGERLAKE \
           USB4 TYPEC TYPEC_UCSI UCSI_ACPI TYPEC_DP_ALTMODE \
           USB_USBNET USB_RTL8152 MISC_RTSX_PCI MMC MMC_REALTEK_PCI \
           MEDIA_SUPPORT MEDIA_USB_SUPPORT MEDIA_CAMERA_SUPPORT VIDEO_DEV USB_VIDEO_CLASS \
           DELL_LAPTOP DELL_WMI DELL_SMBIOS DCDBAS INTEL_HID_EVENT \
           SOUND SND SND_HDA_INTEL SND_HDA_CODEC_REALTEK SND_HDA_CODEC_ALC269 \
           SND_HDA_CODEC_HDMI SND_HDA_CODEC_HDMI_INTEL SND_USB_AUDIO \
           SND_SOC SND_SOC_SOF_TOPLEVEL SND_SOC_SOF_PCI SND_SOC_SOF_INTEL_TOPLEVEL \
           SND_SOC_SOF_TIGERLAKE SND_SOC_SOF_HDA_LINK SND_SOC_SOF_HDA_AUDIO_CODEC \
           SND_SOC_INTEL_MACH SND_SOC_INTEL_SKL_HDA_DSP_GENERIC_MACH \
           INTEL_RAPL X86_PKG_TEMP_THERMAL SENSORS_CORETEMP INTEL_MEI INTEL_MEI_ME; do
    $c -m $s; done
  # yes/no switches that gate the drivers above
  for s in X86_PLATFORM_DEVICES X86_PLATFORM_DRIVERS_DELL PINCTRL POWERCAP \
           MEDIA_CAMERA_SUPPORT MEDIA_USB_SUPPORT PREEMPT \
           SND_SOC_SOF_TOPLEVEL SND_SOC_SOF_INTEL_TOPLEVEL SND_SOC_SOF_HDA_LINK \
           SND_SOC_SOF_HDA_AUDIO_CODEC SND_SOC_INTEL_MACH; do $c -e $s; done
  $c -d PREEMPT_LAZY -d PREEMPT_VOLUNTARY
  # crypto that iwd needs
  for s in KEYS KEY_DH_OPERATIONS ASYMMETRIC_KEY_TYPE ASYMMETRIC_PUBLIC_KEY_SUBTYPE \
           X86_CERTIFICATE_PARSER PKCS7_MESSAGE_PARSER PKCS8_PRIVATE_KEY_PARSER \
           CRYPTO_USER_API_HASH CRYPTO_USER_API_SKCIPHER CRYPTO_AES CRYPTO_ECB \
           CRYPTO_CBC CRYPTO_CMAC CRYPTO_HMAC CRYPTO_MD5 CRYPTO_SHA1 \
           CRYPTO_SHA256 CRYPTO_SHA512 CRYPTO_RSA; do $c -e $s; done
  $c --set-str LOCALVERSION -latitude
  make olddefconfig
}

kernel_verify() {
  local s bad=
  for s in BLK_DEV_NVME EXT4_FS VFAT_FS EFI_STUB DEVTMPFS TMPFS DRM_I915 IWLWIFI \
           IWLMVM E1000E USB_XHCI_PCI I2C_HID_ACPI PINCTRL_TIGERLAKE \
           SND_SOC_SOF_TIGERLAKE USB_VIDEO_CLASS TYPEC_UCSI; do
    grep -q "^CONFIG_$s=[ym]" .config || bad+=" $s"
  done
  [[ -z $bad ]] || die "kernel options missing:$bad"
}

# ---------------------------------------------------------------- chroot stage
step() {            # step NAME FUNCTION : skip if already done
  [[ -e /root/.done-$1 ]] && return 0
  say "$1"; "$2"; touch "/root/.done-$1"
}
em() { emerge --noreplace --autounmask=y --autounmask-write=y --autounmask-continue=y "$@"; }

portage_setup() {
  emerge-webrsync
  mkdir -p /etc/portage/{package.use,package.accept_keywords,package.license,package.mask,repos.conf}
  cat >> /etc/portage/make.conf <<EOC

COMMON_FLAGS="-march=tigerlake -O2 -pipe"
CFLAGS="\${COMMON_FLAGS}"
CXXFLAGS="\${COMMON_FLAGS}"
MAKEOPTS="-j16 -l17"
EMERGE_DEFAULT_OPTS="--jobs=3 --load-average=16 --with-bdeps=y"
VIDEO_CARDS="intel"
INPUT_DEVICES="libinput"
USE="wayland alsa pipewire dbus -X -systemd -elogind -gnome -kde -pulseaudio"
ACCEPT_LICENSE="@FREE @BINARY-REDISTRIBUTABLE"
EOC
  cat > /etc/portage/package.use/latitude <<'EOC'
sys-apps/systemd-utils -udev tmpfiles
sys-auth/seatd builtin server
media-video/pipewire sound-server pipewire-alsa dbus
media-libs/mesa vulkan -llvm
dev-libs/libinput -wacom
sys-firmware/intel-microcode split-ucode -initramfs
EOC
  cat > /etc/portage/package.accept_keywords/latitude <<'EOC'
gui-wm/hyprland ~amd64
dev-libs/hypr* ~amd64
dev-util/hyprwayland-scanner ~amd64
gui-libs/aquamarine ~amd64
gui-libs/hypr* ~amd64
dev-libs/skalibs ~amd64
sys-fs/mdevd ~amd64
EOC
  em app-portage/cpuid2cpuflags
  echo "*/* $(cpuid2cpuflags)" > /etc/portage/package.use/cpu-flags
  em app-eselect/eselect-repository dev-vcs/git
  grep -q ' guru ' <<<"$(eselect repository list -i)" || eselect repository enable guru
  emaint sync -r guru
}

# mdevd + libudev-zero replace udev/eudev cleanly without fork-per-event races
udev_zero() {
  local r=/var/db/repos/local
  mkdir -p $r/{metadata,profiles,sys-libs/libudev-zero,virtual/libudev,virtual/udev}
  echo "masters = gentoo" > $r/metadata/layout.conf
  echo "thin-manifests = true" >> $r/metadata/layout.conf
  echo local > $r/profiles/repo_name
  printf '[local]\nlocation = %s\npriority = 100\n' $r > /etc/portage/repos.conf/local.conf

  cat > $r/sys-libs/libudev-zero/libudev-zero-1.0.3.ebuild <<'EOC'
EAPI=8
inherit toolchain-funcs
DESCRIPTION="Daemonless libudev replacement"
HOMEPAGE="https://github.com/illiliti/libudev-zero"
SRC_URI="https://github.com/illiliti/libudev-zero/archive/${PV}.tar.gz -> ${P}.tar.gz"
LICENSE="ISC"
SLOT="0"
KEYWORDS="amd64"
src_compile() {
	emake CC="$(tc-getCC)" AR="$(tc-getAR)"
	$(tc-getCC) ${CFLAGS} ${LDFLAGS} contrib/helper.c -o helper || die
}
src_install() {
	emake DESTDIR="${D}" PREFIX=/usr LIBDIR="/usr/$(get_libdir)" install
	exeinto /usr/libexec
	newexe helper libudev-zero-helper
}
EOC
  cat > $r/virtual/libudev/libudev-999.ebuild <<'EOC'
EAPI=8
inherit multilib-build
DESCRIPTION="libudev provided by libudev-zero"
SLOT="0/1"
KEYWORDS="amd64"
IUSE="static-libs systemd"
RDEPEND="sys-libs/libudev-zero"
EOC
  cat > $r/virtual/udev/udev-999.ebuild <<'EOC'
EAPI=8
DESCRIPTION="udev provided by mdevd and libudev-zero"
SLOT="0"
KEYWORDS="amd64"
IUSE="systemd"
RDEPEND="sys-libs/libudev-zero"
EOC
  local e
  for e in $r/*/*/*.ebuild; do ebuild "$e" manifest; done
  printf 'sys-apps/systemd-utils[udev]\nsys-fs/udev\nsys-fs/eudev\n' > /etc/portage/package.mask/udev
  emerge --unmerge sys-fs/udev-init-scripts || true
  FEATURES="-protect-owned -collision-protect" emerge -1 --jobs=1 \
    sys-apps/systemd-utils virtual/udev::local virtual/libudev::local sys-libs/libudev-zero
  em sys-fs/mdevd
}

base_pkgs() {
  emerge -uDN --autounmask-continue=y @world
  em sys-apps/busybox sys-apps/kmod sys-kernel/linux-firmware sys-firmware/sof-firmware \
     sys-firmware/intel-microcode sys-libs/timezone-data app-admin/doas \
     sys-fs/e2fsprogs sys-fs/dosfstools sys-boot/efibootmgr \
     net-wireless/iwd net-misc/dhcpcd net-dns/openresolv net-misc/chrony \
     sys-devel/bc sys-devel/flex sys-devel/bison virtual/libelf dev-libs/openssl \
     sys-apps/pciutils sys-apps/usbutils
}

desktop_pkgs() {
  em sys-auth/seatd sys-apps/dbus media-libs/mesa \
     gui-wm/hyprland gui-apps/foot gui-apps/fuzzel \
     media-video/pipewire media-video/wireplumber media-sound/alsa-utils \
     media-sound/playerctl app-misc/brightnessctl gui-apps/wl-clipboard \
     media-fonts/dejavu media-fonts/noto-emoji
}

kernel_build() {
  local base=https://cdn.kernel.org/pub/linux/kernel/v7.x t=linux-$KVER.tar.xz
  cd /usr/src
  wget -c "$base/$t"
  wget -qO sha256sums.asc "$base/sha256sums.asc"
  grep " $t\$" sha256sums.asc | sha256sum -c -
  rm -rf "linux-$KVER"; tar xf "$t"; cd "linux-$KVER"
  kernel_config
  # built-in cmdline and early microcode (Tiger Lake-H: 06-8d-01)
  ./scripts/config --set-str CMDLINE "root=PARTUUID=$ROOT_PARTUUID rw quiet"
  if [[ -f /lib/firmware/intel-ucode/06-8d-01 ]]; then
    ./scripts/config --set-str EXTRA_FIRMWARE intel-ucode/06-8d-01 \
                     --set-str EXTRA_FIRMWARE_DIR /lib/firmware
  fi
  make olddefconfig
  kernel_verify
  make -j16
  make modules_install
  mkdir -p /boot/EFI/Gentoo /boot/EFI/BOOT
  cp arch/x86/boot/bzImage /boot/EFI/Gentoo/vmlinuz.efi
  cp arch/x86/boot/bzImage /boot/EFI/BOOT/BOOTX64.EFI
  cp .config /boot/config-$KVER
  grep -q 'Gentoo 5521' <<<"$(efibootmgr)" || efibootmgr -c -d "$DISK" -p 1 \
    -L "Gentoo 5521" -l '\EFI\Gentoo\vmlinuz.efi'
}

system_config() {
  echo "hostname=\"$HOSTN\"" > /etc/conf.d/hostname
  cp "/usr/share/zoneinfo/$TZNAME" /etc/localtime
  echo "$TZNAME" > /etc/timezone
  cat > /etc/fstab <<EOC
UUID=$(blkid -s UUID -o value "$(part 2)")  /      ext4  noatime          0 1
UUID=$(blkid -s UUID -o value "$(part 1)")  /boot  vfat  noatime,umask=0077 0 2
tmpfs  /var/tmp/portage  tmpfs  size=20G,uid=portage,gid=portage,mode=775,noatime 0 0
EOC

  # mdevd.conf: strict single-action rules with '-' fallthrough for libudev-zero-helper
  cat > /etc/mdevd.conf <<'EOC'
-$MODALIAS=.*                   root:root  660  @modprobe -qb "$MODALIAS"
-SUBSYSTEM=drm;card[0-9]*        root:video 660  =dri/
-SUBSYSTEM=drm;renderD[0-9]*     root:video 660  =dri/
SUBSYSTEM=drm;.*                 root:video 660  */usr/libexec/libudev-zero-helper
-SUBSYSTEM=input;event[0-9]*     root:input 660  =input/
-SUBSYSTEM=input;mice            root:input 660  =input/
-SUBSYSTEM=input;mouse[0-9]*     root:input 660  =input/
SUBSYSTEM=input;.*               root:input 660  */usr/libexec/libudev-zero-helper
SUBSYSTEM=sound;pcm.*            root:audio 660  =snd/
SUBSYSTEM=sound;control.*        root:audio 660  =snd/
SUBSYSTEM=sound;timer            root:audio 660  =snd/
SUBSYSTEM=sound;seq              root:audio 660  =snd/
SUBSYSTEM=sound;.*               root:audio 660
video[0-9]*                      root:video 660
media[0-9]*                      root:video 660
rfkill                           root:root  664
null|zero|full|random|urandom    root:root  666
tty                              root:tty   666
ptmx                             root:tty   666
.*                               root:root  660
EOC
  cp /etc/mdevd.conf /etc/mdev.conf

  cat > /etc/init.d/mdevd <<'EOC'
#!/sbin/openrc-run
description="skarnet mdevd netlink daemon and coldplug"
command="/bin/mdevd"
command_args="-f /etc/mdevd.conf"
command_background=true
pidfile="/run/mdevd.pid"

depend() {
	provide dev
	need sysfs
	before checkfs fsck modules
}

start_post() {
	/bin/mdevd-coldplug
	find /sys/devices -name modalias -exec cat {} + 2>/dev/null | sort -u |
		xargs modprobe -abq 2>/dev/null || true
	/bin/mdevd-coldplug
}
EOC

  cat > /etc/local.d/backlight.start <<'EOC'
#!/bin/sh
for f in /sys/class/backlight/*/brightness; do chgrp video "$f"; chmod g+w "$f"; done
EOC
  chmod +x /etc/init.d/mdevd /etc/local.d/backlight.start

  local s
  for s in udev udev-trigger udev-settle systemd-udevd systemd-udev-trigger; do
    rc-update del $s sysinit 2>/dev/null || true
  done
  rc-update add mdevd sysinit
  for s in seatd dbus iwd dhcpcd chronyd local; do rc-update add $s default; done

  mkdir -p /etc/iwd
  printf '[General]\nEnableNetworkConfiguration=true\n\n[Network]\nNameResolvingService=resolvconf\n' > /etc/iwd/main.conf
  echo "denyinterfaces wlan*" >> /etc/dhcpcd.conf

  # busybox userland for your login shell; root keeps bash for Portage
  mkdir -p /usr/local/busybox
  busybox --install -s /usr/local/busybox
  rm -f /usr/local/busybox/{su,login,passwd,mount,umount,modprobe}
  grep -qx /bin/ash /etc/shells || echo /bin/ash >> /etc/shells
  [[ -e /bin/ash ]] || ln -s busybox /bin/ash
  cat > /etc/profile.d/zz-busybox.sh <<'EOC'
if [ -z "$BASH_VERSION" ] && [ "$(id -u)" != 0 ]; then
	PATH=/usr/local/busybox:$PATH
fi
if [ -z "$XDG_RUNTIME_DIR" ]; then
	export XDG_RUNTIME_DIR=/tmp/runtime-$(id -u)
	[ -d "$XDG_RUNTIME_DIR" ] || mkdir -m 700 "$XDG_RUNTIME_DIR"
fi
EOC
  echo "permit persist :wheel" > /etc/doas.conf; chmod 600 /etc/doas.conf
}

user_config() {
  id "$USERN" &>/dev/null || useradd -m -s /bin/ash "$USERN"
  local g
  for g in wheel audio video input seat usb plugdev; do
    getent group $g >/dev/null || groupadd -r $g
    gpasswd -a "$USERN" $g >/dev/null
  done
  local h=/home/$USERN
  mkdir -p $h/.config/hypr
  cat > $h/.config/hypr/hyprland.lua <<'EOC'
-- external screens: highest refresh rate (your JVC should get 144 Hz)
hl.monitor({ output = "", mode = "highrr", position = "auto", scale = 1 })
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = 1 })

hl.config({
  input = { kb_layout = "us", touchpad = { natural_scroll = true } },
  general = { gaps_in = 3, gaps_out = 6, border_size = 2 },
  decoration = { blur = { enabled = false }, shadow = { enabled = false } },
  misc = { vrr = 2, disable_hyprland_logo = true },
})

hl.on("hyprland.start", function()
  hl.exec_cmd("gentoo-pipewire-launcher restart")
end)

local m = "SUPER"
hl.bind(m .. " + Return", hl.dsp.exec_cmd("foot"))
hl.bind(m .. " + D", hl.dsp.exec_cmd("fuzzel"))
hl.bind(m .. " + Q", hl.dsp.window.close())
hl.bind(m .. " + F", hl.dsp.window.fullscreen())
hl.bind(m .. " + SHIFT + E", hl.dsp.exit())
for i = 1, 9 do
  hl.bind(m .. " + " .. i, hl.dsp.focus({ workspace = i }))
  hl.bind(m .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end
for key, dir in pairs({ H = "l", J = "d", K = "u", L = "r" }) do
  hl.bind(m .. " + " .. key, hl.dsp.focus({ direction = dir }))
end
local function key(k, cmd) hl.bind(k, hl.dsp.exec_cmd(cmd), { locked = true }) end
key("XF86AudioRaiseVolume", "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+")
key("XF86AudioLowerVolume", "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")
key("XF86AudioMute", "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")
key("XF86AudioMicMute", "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle")
key("XF86MonBrightnessUp", "brightnessctl set 5%+")
key("XF86MonBrightnessDown", "brightnessctl set 5%-")
EOC
  cat > /usr/local/bin/desktop <<'EOC'
#!/bin/sh
. /etc/profile
if command -v start-hyprland >/dev/null; then
	exec dbus-run-session start-hyprland
fi
exec dbus-run-session Hyprland
EOC
  chmod +x /usr/local/bin/desktop
  chown -R "$USERN:" $h
  say "Password for root";    until passwd root; do :; done
  say "Password for $USERN";  until passwd "$USERN"; do :; done
}

chroot_stage() {
  set +eu; trap - ERR; source /etc/profile; set -eu
  trap 'echo "Failed at line $LINENO; fix it and rerun with --resume" >&2' ERR
  # shellcheck disable=SC1090
  source $ENVF
  step portage  portage_setup
  step udevzero udev_zero
  step base     base_pkgs
  step desktop  desktop_pkgs
  step kernel   kernel_build
  step config   system_config
  step user     user_config
}

# ---------------------------------------------------------------- live ISO stage
preflight() {
  [[ $EUID == 0 ]] || die "run as root"
  [[ -d /sys/firmware/efi ]] || die "boot the ISO in UEFI mode"
  wget -q --spider https://distfiles.gentoo.org || die "no network (use net-setup or iwctl)"
  grep -q 5521 /sys/class/dmi/id/product_name || say "WARNING: this is not a Latitude 5521"
}

select_disk() {
  if [[ -n $DISK ]]; then
    [[ -b $DISK ]] || die "$DISK not found (set SATA mode to AHCI in the BIOS)"
    return 0
  fi

  say "Available block devices"
  mapfile -t devs < <(lsblk -dpno NAME,SIZE,MODEL,TRAN,TYPE | awk '$NF=="disk"{print $1}')
  (( ${#devs[@]} > 0 )) || die "no disks found (set SATA mode to AHCI in the BIOS)"

  local i info
  for i in "${!devs[@]}"; do
    info=$(lsblk -dno SIZE,MODEL,TRAN "${devs[$i]}" | xargs)
    printf '  [%d] %s  (%s)\n' "$((i + 1))" "${devs[$i]}" "$info"
  done

  local choice
  while true; do
    read -rp "Select target disk number [1-${#devs[@]}]: " choice
    if [[ $choice =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#devs[@]} )); then
      DISK="${devs[$((choice - 1))]}"
      break
    fi
    printf 'Invalid selection.\n'
  done
}

ask() {
  select_disk
  printf '\nSelected disk:\n'
  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT,MODEL "$DISK"
  local ok
  read -rp "Type $DISK to ERASE it completely: " ok
  [[ $ok == "$DISK" ]] || die "aborted"
  read -rp "Hostname [latitude]: " HOSTN; HOSTN=${HOSTN:-latitude}
  read -rp "Username: " USERN
  [[ $USERN =~ ^[a-z][a-z0-9_-]*$ ]] || die "invalid username"
  read -rp "Timezone, e.g. America/Port_of_Spain [UTC]: " TZNAME; TZNAME=${TZNAME:-UTC}
}

partition() {
  say "Partitioning $DISK"
  wipefs -a "$DISK"
  printf 'label: gpt\nsize=1GiB, type=U\ntype=L\n' | sfdisk "$DISK"
  udevadm settle
  mkfs.vfat -F32 -n EFI "$(part 1)"
  mkfs.ext4 -F -L gentoo "$(part 2)"
}

mount_all() {
  mkdir -p $MNT
  mountpoint -q $MNT || mount -o noatime "$(part 2)" $MNT
  mkdir -p $MNT/boot
  mountpoint -q $MNT/boot || mount "$(part 1)" $MNT/boot
}

stage3() {
  say "Fetching musl OpenRC stage3"
  cd $MNT
  local path f
  path=$(wget -qO- "$MIRROR/latest-stage3-amd64-musl-openrc.txt" |
         awk '/\.tar\.xz/{print $1; exit}')
  [[ -n $path ]] || die "could not find a stage3"
  f=${path##*/}
  wget -c "$MIRROR/$path" "$MIRROR/$path.sha256" "$MIRROR/$path.asc"
  gpg --import /usr/share/openpgp-keys/gentoo-release.asc
  gpg --verify "$f.asc" "$f" || die "bad stage3 signature"
  awk -v f="$f" '$2==f && length($1)==64' "$f.sha256" | sha256sum -c -
  tar xpf "$f" --xattrs-include='*.*' --numeric-owner
  rm -f "$f" "$f.sha256" "$f.asc"
}

enter() {
  cp --dereference /etc/resolv.conf $MNT/etc/
  cp "$SELF" $MNT/root/install.sh
  mountpoint -q $MNT/proc || mount -t proc proc $MNT/proc
  local d
  for d in sys dev run; do
    mountpoint -q $MNT/$d || { mount --rbind /$d $MNT/$d; mount --make-rslave $MNT/$d; }
  done
  mountpoint -q $MNT/dev/shm || mount -t tmpfs -o nosuid,nodev shm $MNT/dev/shm
  mkdir -p $MNT/var/tmp/portage
  mountpoint -q $MNT/var/tmp/portage ||
    mount -t tmpfs -o size=20G,mode=775 tmpfs $MNT/var/tmp/portage
  chroot $MNT /bin/bash /root/install.sh --chroot
}

main() {
  case ${1:-} in
    --chroot) chroot_stage; return ;;
    --resume) preflight
              [[ -f $MNT$ENVF ]] || die "nothing to resume (mount root at $MNT first if rebooted)"
              # shellcheck disable=SC1090
              source $MNT$ENVF
              mount_all
              [[ -x $MNT/bin/bash ]] || die "stage3 incomplete, start fresh" ;;
    "")       preflight; ask; partition; mount_all; stage3
              { declare -p HOSTN USERN TZNAME DISK
                echo "ROOT_PARTUUID=$(blkid -s PARTUUID -o value "$(part 2)")"
              } | sed 's/^declare -[^ ]* //' > $MNT$ENVF ;;
    *)        die "usage: $0 [--resume]" ;;
  esac
  enter
  say "Done. 'umount -R $MNT', remove the USB, reboot, log in and run: desktop"
}
main "$@"
