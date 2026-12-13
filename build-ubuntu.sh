#!/usr/bin/env bash
# Ubuntu 26.04.1 LTS on the Xiaomi Pad 5 (nabu) - UEFI + GRUB, mainline 6.11.
#
#   build-ubuntu.sh prepare   clone the kernel + packaging, fetch the base tarball
#   build-ubuntu.sh kernel    Image.gz + sm8150-xiaomi-nabu.dtb + modules
#   build-ubuntu.sh debs      linux-xiaomi-nabu / firmware-nabu / alsa-nabu .debs
#   build-ubuntu.sh rootfs    ubuntu-base 26.04.1 + Phosh + the nabu debs
#   build-ubuntu.sh image     rootfs.img (ext4, 4096) + esp.img (FAT32 + GRUB)
#   build-ubuntu.sh bootimg  boot.img (v2) for the fastboot layout, no ESP needed
#   build-ubuntu.sh verify    gate: kernel/dtb magic, e2fsck, UFS, ESP
#   build-ubuntu.sh release   out/<release>/ + SHA256SUMS + flash.sh
#   build-ubuntu.sh all       the above, in order
#
# Must run as root (mounts, chroot, loop devices). Every stage is marked in
# work/.done-<stage>; FORCE=1 redoes one. See README.md and UBUNTU-ONLY.md.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
# Run from a private copy. bash reads a script incrementally, so editing this
# file while a stage runs makes the running shell execute fragments of the new
# text (one build died with "line 373: d: command not found" that way).
if [ "${GBOS_SELFCOPY:-0}" != "1" ]; then
  W=${GBOS_WORK:-$ROOT/work}
  mkdir -p "$W"
  cp -f "$0" "$W/.build-ubuntu.run.sh"
  GBOS_SELFCOPY=1 GBOS_ROOT="$ROOT" exec bash "$W/.build-ubuntu.run.sh" "$@"
fi
[ -n "${GBOS_ROOT:-}" ] && ROOT=$GBOS_ROOT
W=${GBOS_WORK:-$ROOT/work}
UP=$W/upstream
DL=$W/dl
OUT=$ROOT/out
REL=${GBOS_RELEASE:-ubuntu-nabu-26.04.1}
# where the root filesystem lives: 'linux' for the UEFI/GRUB layout, 'userdata'
# for the fastboot layout (pmOS-style boot.img, no ESP, no bootloader patch)
ROOT_PART=${GBOS_ROOT_PART:-linux}

BASE_VER=${GBOS_BASE_VER:-26.04.1}
BASE_SUITE=${GBOS_BASE_SUITE:-resolute}
BASE_URL=https://cdimage.ubuntu.com/ubuntu-base/releases/$BASE_VER/release/ubuntu-base-$BASE_VER-base-arm64.tar.gz

KREPO=${GBOS_KREPO:-https://gitlab.com/sm8150-mainline/linux}
KBRANCH=${GBOS_KBRANCH:-sm8150/6.17}
PKGREPO=https://github.com/map220v/ubuntu-xiaomi-nabu

R=$W/rootfs                       # unpacked root filesystem
DEBS=$W/debs                      # packaging trees
K=$UP/sm8150-mainline             # kernel source
P=$UP/ubuntu-xiaomi-nabu          # DEBIAN dirs + firmware + UCM

log() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
die() { printf '\033[1;31m!! %s\033[0m\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "missing host tool: $1"; }

# Never delete a tree that still has bind mounts under it: rm -rf through a
# mount reaches the host (that is how /dev was emptied once).
safe_rm_rf() {
  local p=$1
  [ -e "$p" ] || return 0
  if mountpoint -q "$p"; then umount -R "$p" 2>/dev/null || true; fi
  if findmnt -R -o TARGET -n "$p" 2>/dev/null | grep -q .; then
    findmnt -R -o TARGET -n "$p" | tac | while read -r m; do umount -l "$m" 2>/dev/null || true; done
  fi
  rm -rf "$p"
}

done_marker() { echo "$W/.done-$1"; }
stage_done()  { [ -f "$(done_marker "$1")" ] && [ "${FORCE:-0}" != "1" ]; }
mark_done()   { date -u +%FT%TZ > "$(done_marker "$1")"; }
skip_or_run() {
  local s=$1
  if stage_done "$s"; then log "$s: already done ($(cat "$(done_marker "$s")"))"; return 1; fi
  return 0
}

kernel_ver() { cat "$K/include/config/kernel.release"; }

# ---------------------------------------------------------------- prepare
stage_prepare() {
  skip_or_run prepare || return 0
  need git; need curl; need tar
  mkdir -p "$UP" "$DL" "$W/logs"

  log "host tools"
  local missing=()
  for t in aarch64-linux-gnu-gcc rsync mkfs.vfat qemu-aarch64-static dpkg-deb; do
    command -v "$t" >/dev/null || missing+=("$t")
  done
  if [ ${#missing[@]} -gt 0 ]; then
    log "installing: ${missing[*]}"
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
      gcc-aarch64-linux-gnu rsync dosfstools qemu-user-static dpkg-dev >/dev/null 2>&1 || true
  fi
  for t in aarch64-linux-gnu-gcc rsync mkfs.vfat qemu-aarch64-static; do
    printf '%-26s ' "$t"; command -v "$t" || die "still missing: $t"
  done

  if [ ! -d "$K/.git" ] || ! git -C "$K" rev-parse HEAD >/dev/null 2>&1 \
     || [ "$(git -C "$K" rev-parse --abbrev-ref HEAD 2>/dev/null)" != "$KBRANCH" ]; then
    safe_rm_rf "$K"
    git clone --depth 1 --branch "$KBRANCH" "$KREPO" "$K"
  fi
  log "kernel: $(git -C "$K" log -1 --format='%h %cd %s' --date=short)"

  if [ ! -d "$P/.git" ] || ! git -C "$P" rev-parse HEAD >/dev/null 2>&1; then
    safe_rm_rf "$P"
    git clone --depth 1 "$PKGREPO" "$P"
  fi
  log "packaging: $(git -C "$P" log -1 --format='%h %cd %s' --date=short)"

  [ -f "$DL/$(basename "$BASE_URL")" ] || curl -fsSL --retry 3 -o "$DL/$(basename "$BASE_URL")" "$BASE_URL"
  log "base: $(du -h "$DL/$(basename "$BASE_URL")" | cut -f1) $(basename "$BASE_URL")"
  mark_done prepare
}

# ----------------------------------------------------------------- kernel
stage_kernel() {
  skip_or_run kernel || return 0
  need make; need aarch64-linux-gnu-gcc; need pahole
  cd "$K"
  export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
  log "config: defconfig + sm8150.config"
  make -j"$(nproc)" defconfig > "$W/logs/kernel-defconfig.log" 2>&1
  local frag=arch/arm64/configs/sm8150.config
  [ -f "$frag" ] || die "sm8150.config missing in $KBRANCH"
  # the fragment is committed with CRLF; kconfig keeps the \r and then rejects
  # "y\r" as a bool value, silently dropping every nabu option
  tr -d '\r' < "$frag" > "$W/sm8150.config.lf"
  scripts/kconfig/merge_config.sh -m -O . .config "$W/sm8150.config.lf" \
    > "$W/logs/kernel-merge.log" 2>&1
  make olddefconfig >> "$W/logs/kernel-merge.log" 2>&1
  # Waydroid mounts /dev/binderfs; without it the container never starts
  scripts/config --file .config --enable ANDROID_BINDERFS
  # no git-describe suffix and no "+" for a dirty tree: the release string must
  # not depend on the checkout (the Android side learned this the hard way)
  scripts/config --file .config --disable LOCALVERSION_AUTO
  : > .scmversion
  make olddefconfig >> "$W/logs/kernel-merge.log" 2>&1

  # optional: cap UFS at 201.5 MHz for tablets whose Samsung UFS crashes
  if [ "${GBOS_UFS_SLOWDOWN:-0}" = "1" ]; then
    log "UFS slowdown patch (GBOS_UFS_SLOWDOWN=1)"
    sed -i 's/<37500000 300000000>/<37500000 201500000>/g' \
      arch/arm64/boot/dts/qcom/sm8150.dtsi
    grep -c '201500000' arch/arm64/boot/dts/qcom/sm8150.dtsi
  fi
  grep -E '^CONFIG_LOCALVERSION=|^CONFIG_MODULES=|^CONFIG_ANDROID_BINDER_IPC=' .config || true
  # a fragment that did not apply is the silent failure mode: check its markers
  for sym in CONFIG_DRM_PANEL_NOVATEK_NT36523 CONFIG_TOUCHSCREEN_NT36523_SPI \
             CONFIG_SND_SOC_CS35L41_I2C CONFIG_ANDROID_BINDERFS; do
    grep -q "^$sym=" .config || die "$sym did not survive the merge (CRLF fragment?)"
  done

  log "build: Image.gz + modules + dtbs"
  # the branch tip's new sm8150-xiaomi-raphael.dts does not compile (missing
  # 'ipa' label); comment it out once, then build every dtb normally. Building a
  # single dtb by path does not work: kbuild doubles the prefix.
  if grep -q '^[^#].*sm8150-xiaomi-raphael\.dtb' arch/arm64/boot/dts/qcom/Makefile; then
    sed -i '/^[^#].*sm8150-xiaomi-raphael\.dtb/s/^/# /' arch/arm64/boot/dts/qcom/Makefile
  fi
  make -j"$(nproc)" Image.gz modules dtbs > "$W/logs/kernel-build.log" 2>&1 \
    || { tail -25 "$W/logs/kernel-build.log"; die "kernel build failed"; }
  log "release: $(kernel_ver)"
  ls -l arch/arm64/boot/Image.gz arch/arm64/boot/dts/qcom/sm8150-xiaomi-nabu.dtb
  mark_done kernel
}

# ------------------------------------------------------------------- debs
stage_debs() {
  skip_or_run debs || return 0
  [ -f "$K/arch/arm64/boot/Image.gz" ] || die "run the kernel stage first"
  export ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
  local ver; ver=$(kernel_ver)

  # --- linux-xiaomi-nabu: Image.gz + dtb + modules
  local d=$DEBS/linux-xiaomi-nabu
  rm -rf "$d"; mkdir -p "$d/DEBIAN" "$d/boot"
  cp "$P/linux-xiaomi-nabu/DEBIAN/control" "$d/DEBIAN/"
  sed -i "s/^Version:.*/Version: $ver/" "$d/DEBIAN/control"
  # upstream already has a (multi-line) Description; replace it, do not add a second
  sed -i '/^Description:/,$d' "$d/DEBIAN/control"
  cat >> "$d/DEBIAN/control" <<EOF
Depends: kmod, initramfs-tools
Description: Kernel and modules for the Xiaomi Pad 5 (nabu)
 Mainline $ver with the nabu device tree, built from $KBRANCH.
EOF
  cp "$K/arch/arm64/boot/Image.gz"          "$d/boot/vmlinuz-$ver"
  cp "$K/arch/arm64/boot/dts/qcom/sm8150-xiaomi-nabu.dtb" "$d/boot/dtb-$ver"
  make -C "$K" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
    INSTALL_MOD_PATH="$d" modules_install > "$W/logs/modules-install.log" 2>&1
  rm -f "$d/lib/modules/$ver/build" "$d/lib/modules/$ver/source"
  dpkg-deb --root-owner-group -Zxz --build "$d" "$DEBS/linux-xiaomi-nabu.deb" >/dev/null

  # --- alsa-nabu: the UCM2 files only
  local a=$DEBS/alsa-nabu
  rm -rf "$a"; mkdir -p "$a/DEBIAN"
  cp -a "$P/alsa-xiaomi-nabu/usr" "$a/"
  cat > "$a/DEBIAN/control" <<EOF
Package: alsa-nabu
Version: 1.0
Architecture: all
Depends: alsa-ucm-conf
Maintainer: gbos-nabu <noreply@localhost>
Description: ALSA UCM2 configuration for the Xiaomi Pad 5 (nabu)
 CS35L41 speaker and WCD9340 microphone routes for sm8150/nabu.
EOF
  dpkg-deb --root-owner-group --build "$a" "$DEBS/alsa-nabu.deb" >/dev/null

  log "built:"; ls -l "$DEBS"/*.deb
  mark_done debs
}

# ------------------------------------------------------ firmware (rootfs)
# linux-firmware already ships ath10k/WCN3990, cirrus and regulatory.db; ship
# only the nabu-specific blobs, otherwise dpkg refuses the file overwrite.
build_firmware_deb() {
  local d=$DEBS/firmware-nabu
  rm -rf "$d"; mkdir -p "$d/DEBIAN"
  local src=$P/firmware-xiaomi-nabu/usr/lib/firmware
  local n=0 skipped=0
  while IFS= read -r f; do
    local rel=${f#"$src"/}
    if [ -e "$R/usr/lib/firmware/$rel" ]; then skipped=$((skipped+1)); continue; fi
    install -Dm644 "$f" "$d/usr/lib/firmware/$rel"; n=$((n+1))
  done < <(find "$src" -type f)
  cat > "$d/DEBIAN/control" <<EOF
Package: firmware-nabu
Version: 1.0
Architecture: all
Maintainer: gbos-nabu <noreply@localhost>
Description: Nabu-specific firmware for the Xiaomi Pad 5
 Remoteproc firmware (adsp/cdsp/modem/venus/wlanmdsp, a640 zap shader),
 qca Bluetooth and the Novatek touch controller. Files already provided by
 linux-firmware are not duplicated.
EOF
  dpkg-deb --root-owner-group -Zxz --build "$d" "$DEBS/firmware-nabu.deb" >/dev/null
  log "firmware-nabu.deb: $n nabu files, $skipped already in linux-firmware"
}

# ----------------------------------------------------------------- rootfs
stage_rootfs() {
  skip_or_run rootfs || return 0
  [ -f "$DEBS/linux-xiaomi-nabu.deb" ] || die "run the debs stage first"
  command -v qemu-aarch64-static >/dev/null || die "install qemu-user-static"
  local ver; ver=$(kernel_ver)

  log "unpack ubuntu-base $BASE_VER"
  safe_rm_rf "$R"; mkdir -p "$R"
  tar -xzf "$DL/$(basename "$BASE_URL")" -C "$R"
  install -m755 "$(command -v qemu-aarch64-static)" "$R/usr/bin/"

  for m in proc sys dev dev/pts; do mkdir -p "$R/$m"; mount --bind "/$m" "$R/$m"; done
  cleanup_mounts() { for m in dev/pts dev sys proc; do mountpoint -q "$R/$m" && umount "$R/$m" || true; done; }
  trap cleanup_mounts RETURN

  printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > "$R/etc/resolv.conf"
  echo xiaomi-nabu > "$R/etc/hostname"
  printf '127.0.0.1 localhost\n127.0.1.1 xiaomi-nabu\n' > "$R/etc/hosts"
  cat > "$R/etc/apt/sources.list" <<EOF
deb http://ports.ubuntu.com/ubuntu-ports $BASE_SUITE main universe
deb http://ports.ubuntu.com/ubuntu-ports $BASE_SUITE-updates main universe
deb http://ports.ubuntu.com/ubuntu-ports $BASE_SUITE-security main universe
EOF
  # 24.04+ bases also ship a deb822 file; two lists would duplicate every package
  rm -f "$R"/etc/apt/sources.list.d/ubuntu.sources
  export DEBIAN_FRONTEND=noninteractive
  log "apt update"
  chroot "$R" apt-get update -qq > "$W/logs/apt-update.log" 2>&1

  log "install the system + Phosh session"
  # u-boot-tools is pulled in by grub and breaks its postinst; gdm3 gives us the
  # autologin session; libcamera-tools/vulkan-tools are there to check hardware.
  chroot "$R" apt-get install -y -qq --no-install-recommends \
    systemd-sysv initramfs-tools kmod udev dbus sudo openssh-server \
    ca-certificates curl nano bash-completion locales xdg-utils \
    systemd-timesyncd util-linux-extra \
    network-manager wpasupplicant iw rfkill \
    pipewire pipewire-pulse wireplumber alsa-ucm-conf alsa-utils \
    bluez \
    phosh phoc phosh-osk-stevia phosh-mobile-tweaks phosh-mobile-settings \
    gdm3 xwayland gnome-session-bin gnome-settings-daemon gnome-keyring \
    polkitd upower power-profiles-daemon \
    gvfs gvfs-backends xdg-user-dirs xdg-desktop-portal xdg-desktop-portal-gtk \
    fonts-noto-core fonts-noto-color-emoji fonts-noto-ui-core \
    iio-sensor-proxy wlr-randr libinput-tools evtest usbutils pciutils \
    libcamera-tools vulkan-tools mesa-vulkan-drivers \
    epiphany-browser nautilus loupe gnome-text-editor gnome-calculator \
    gnome-system-monitor gnome-console evince file-roller \
    rmtfs protection-domain-mapper tqftpserv qrtr-tools hexagonrpcd \
    systemd-zram-generator \
    linux-firmware grub-efi-arm64 efibootmgr \
    > "$W/logs/apt-install.log" 2>&1 \
    || { tail -30 "$W/logs/apt-install.log"; die "apt install failed"; }

  log "locale, zram (the tablet has 6 GB)"
  chroot "$R" systemctl enable systemd-timesyncd >> "$W/logs/apt-install.log" 2>&1 || true

  # The app suite. Installed *with* recommends on purpose: these packages rely on
  # them for codecs, plugins and integration.
  log "install the app suite"
  chroot "$R" apt-get install -y -qq \
    epiphany-browser nautilus loupe gnome-text-editor gnome-calculator \
    gnome-system-monitor gnome-console evince file-roller \
    geary gnome-calendar gnome-contacts gnome-clocks gnome-weather gnome-maps \
    gnome-music totem shotwell gnome-screenshot gnome-characters \
    libreoffice-writer libreoffice-calc gnome-disk-utility \
    >> "$W/logs/apt-apps.log" 2>&1 \
    || { tail -20 "$W/logs/apt-apps.log"; die "app suite install failed"; }
  echo 'en_US.UTF-8 UTF-8' > "$R/etc/locale.gen"
  chroot "$R" locale-gen > "$W/logs/locale.log" 2>&1 || true
  chroot "$R" update-locale LANG=en_US.UTF-8 >> "$W/logs/locale.log" 2>&1 || true
  cat > "$R/etc/systemd/zram-generator.conf" <<EOF
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
EOF

  # Waydroid: the kernel now has binderfs; the package comes from the project's
  # own repository, which publishes a resolute tree with arm64 builds.  # Phosh shows its keyboard only when this a11y flag is true. phosh-mobile-tweaks
  # sets it through a *session-scoped* override ([...:Phosh]); if anything writes
  # an explicit value into dconf (the Settings app does) the keyboard is gone and
  # a touch-only tablet is stuck. Ship an unscoped override, re-assert the value
  # at session start, and never lock the screen on a device with no keyboard.
  cat > "$R/usr/share/glib-2.0/schemas/99_gbos-nabu.gschema.override" <<EOF
[org.gnome.desktop.a11y.applications]
screen-keyboard-enabled=true

[org.gnome.desktop.lockdown]
disable-lock-screen=true

[org.gnome.desktop.screensaver]
lock-enabled=false
EOF
  mkdir -p "$R/etc/systemd/user/graphical-session.target.wants"
  cat > "$R/etc/systemd/user/gbos-osk-gate.service" <<EOF
[Unit]
Description=Keep the on-screen keyboard enabled
After=org.gnome.SettingsDaemon.A11ySettings.service mobi.phosh.OSK.target
PartOf=graphical-session.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'sleep 3; gsettings set org.gnome.desktop.a11y.applications screen-keyboard-enabled true'
RemainAfterExit=yes

[Install]
WantedBy=graphical-session.target
EOF
  ln -sf ../gbos-osk-gate.service \
    "$R/etc/systemd/user/graphical-session.target.wants/gbos-osk-gate.service"
  chroot "$R" glib-compile-schemas /usr/share/glib-2.0/schemas

  log "Waydroid repo (best effort - the image is usable without it)"
  mkdir -p "$R/usr/share/keyrings" "$R/etc/apt/sources.list.d"
  if curl -fsSL --retry 2 -o "$R/usr/share/keyrings/waydroid.gpg" https://repo.waydro.id/waydroid.gpg; then
    echo "deb [signed-by=/usr/share/keyrings/waydroid.gpg] https://repo.waydro.id/ resolute main" \
      > "$R/etc/apt/sources.list.d/waydroid.list"
    chroot "$R" apt-get update -qq > "$W/logs/apt-waydroid.log" 2>&1
    chroot "$R" apt-get install -y -qq waydroid >> "$W/logs/apt-waydroid.log" 2>&1 \
      && log "waydroid installed" \
      || log "waydroid install failed, see logs/apt-waydroid.log"
  else
    log "waydroid repo key unavailable, skipped"
  fi

  log "pd-mapper: drop the laptop-only kernel condition"
  sed -i '/ConditionKernelVersion/d' "$R/lib/systemd/system/pd-mapper.service" 2>/dev/null || true

  log "install the nabu debs"
  build_firmware_deb
  install -m644 "$DEBS"/*.deb "$R/tmp/"
  chroot "$R" sh -c "dpkg -i /tmp/linux-xiaomi-nabu.deb /tmp/firmware-nabu.deb /tmp/alsa-nabu.deb" \
    > "$W/logs/dpkg-nabu.log" 2>&1 || { tail -20 "$W/logs/dpkg-nabu.log"; die "dpkg -i failed"; }
  rm -f "$R"/tmp/*.deb

  log "fstab, hostname, user, autologin"
  cat > "$R/etc/fstab" <<EOF
PARTLABEL=$ROOT_PART /          ext4  errors=remount-ro,x-systemd.growfs 0 1
EOF
  if [ "$ROOT_PART" = "linux" ]; then
    cat >> "$R/etc/fstab" <<EOF
PARTLABEL=esp   /boot/efi  vfat  umask=0077                         0 1
EOF
  fi
  chroot "$R" useradd -m -s /bin/bash -G sudo,audio,video,input,render,netdev nabu 2>/dev/null || true
  printf 'nabu:nabu\nroot:root\n' | chroot "$R" chpasswd
  mkdir -p "$R/etc/gdm3"
  cat > "$R/etc/gdm3/custom.conf" <<EOF
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=nabu
WaylandEnable=true
EOF

  log "depmod + initramfs ($ver)"
  chroot "$R" depmod -a "$ver" > "$W/logs/depmod.log" 2>&1
  chroot "$R" update-initramfs -c -k "$ver" > "$W/logs/initramfs.log" 2>&1 \
    || { tail -20 "$W/logs/initramfs.log"; die "update-initramfs failed"; }
  ls -l "$R"/boot/

  chroot "$R" apt-get clean
  rm -f "$R/usr/bin/qemu-aarch64-static"
  cleanup_mounts
  trap - RETURN
  du -sh "$R"
  mark_done rootfs
}

# ------------------------------------------------------------ rootfs image
stage_image() {
  skip_or_run image || return 0
  [ -d "$R/usr/lib/modules" ] || die "run the rootfs stage first"
  local img=$W/rootfs.img
  local mnt=$W/mnt-root

  log "rootfs.img: ext4, 4096-byte blocks, 6 GiB"
  safe_rm_rf "$mnt"; rm -f "$img"; truncate -s 6G "$img"
  mkfs.ext4 -q -F -b 4096 -L linux "$img"
  mkdir -p "$mnt"; mount -o loop "$img" "$mnt"
  rsync -aHAX --numeric-ids --info=progress2 "$R/" "$mnt/" | tail -1
  umount "$mnt"

  if [ "$ROOT_PART" != "linux" ]; then
    log "esp.img: skipped (ROOT_PART=$ROOT_PART uses the fastboot layout)"
    rm -f "$W/esp.img"
    mark_done image
    return 0
  fi

  log "esp.img: FAT32, 512 MiB, GRUB arm64-efi"
  local esp=$W/esp.img
  rm -f "$esp"; truncate -s 512M "$esp"
  mkfs.vfat -F 32 -n esp "$esp" >/dev/null
  mount -o loop "$esp" "$mnt"
  mkdir -p "$R/boot/efi"
  for m in proc sys dev dev/pts; do mount --bind "/$m" "$R/$m"; done
  mount --bind "$mnt" "$R/boot/efi"
  chroot "$R" grub-install --target=arm64-efi --efi-directory=/boot/efi \
    --removable --no-nvram --bootloader-id=ubuntu > "$W/logs/grub-install.log" 2>&1 \
    || { tail -20 "$W/logs/grub-install.log"; die "grub-install failed"; }
  local ver; ver=$(kernel_ver)
  cp "$R/boot/vmlinuz-$ver"                "$mnt/Image.gz"
  cp "$R/boot/dtb-$ver"                    "$mnt/sm8150-xiaomi-nabu.dtb"
  cp "$R/boot/initrd.img-$ver"             "$mnt/initrd.img"
  # grub-install --removable embeds the prefix /EFI/BOOT, so the config has to
  # be there too; /grub/grub.cfg keeps the non-removable layout working.
  local cfg="set timeout=3
set default=0

menuentry 'Ubuntu $BASE_VER (Xiaomi Pad 5)' {
    linux /Image.gz root=PARTLABEL=linux ro quiet console=tty0 fw_devlink=permissive
    devicetree /sm8150-xiaomi-nabu.dtb
    initrd /initrd.img
}"
  mkdir -p "$mnt/grub" "$mnt/EFI/BOOT"
  printf '%s\n' "$cfg" > "$mnt/grub/grub.cfg"
  printf '%s\n' "$cfg" > "$mnt/EFI/BOOT/grub.cfg"
  umount "$R/boot/efi"
  for m in dev/pts dev sys proc; do mountpoint -q "$R/$m" && umount "$R/$m" || true; done
  umount "$mnt" 2>/dev/null || true; rmdir "$mnt" 2>/dev/null || true
  ls -lh "$img" "$esp"
  mark_done image
}

# ---------------------------------------------------------------- boot.img
# Fastboot layout (no ESP, no GRUB, no bootloader patch): the kernel, DTB and
# initramfs go into an Android boot image v2, the rootfs goes on `userdata`.
# This is how postmarketOS boots this tablet.
stage_bootimg() {
  skip_or_run bootimg || return 0
  local ver; ver=$(kernel_ver)
  [ -f "$R/boot/vmlinuz-$ver" ] || die "run the rootfs stage first"
  [ -f "$ROOT/scripts/mkbootimg-nabu.py" ] || die "scripts/mkbootimg-nabu.py missing"
  local out=$W/boot.img
  log "boot.img: header v2, dtb section, root=PARTLABEL=$ROOT_PART"
  python3 "$ROOT/scripts/mkbootimg-nabu.py" build \
    --kernel  "$R/boot/vmlinuz-$ver" \
    --ramdisk "$R/boot/initrd.img-$ver" \
    --dtb     "$R/boot/dtb-$ver" \
    --cmdline "root=PARTLABEL=$ROOT_PART ro quiet console=tty0 console=ttyMSM0,115200 fw_devlink=permissive" \
    --output  "$out"
  python3 "$ROOT/scripts/mkbootimg-nabu.py" dump "$out"
  mark_done bootimg
}

# ----------------------------------------------------------------- verify
# Gate the release the way verify-image.sh gates the Android one: if any of
# this is wrong the tablet does not boot, and the failure is silent.
stage_verify() {
  local ver; ver=$(kernel_ver)
  local img=$W/rootfs.img esp=$W/esp.img
  [ -f "$img" ] || die "run the image stage first"
  local mnt=$W/mnt-verify
  mkdir -p "$mnt"

  log "kernel and dtb"
  gzip -t "$K/arch/arm64/boot/Image.gz" || die "Image.gz is not valid gzip"
  local magic; magic=$(od -An -tx1 -N4 "$K/arch/arm64/boot/dts/qcom/sm8150-xiaomi-nabu.dtb" | tr -d ' \n')
  [ "$magic" = "d00dfeed" ] || die "dtb magic is $magic, expected d00dfeed"
  log "release: $ver"

  log "rootfs.img"
  e2fsck -fn "$img" > "$W/logs/e2fsck.log" 2>&1 || { tail -5 "$W/logs/e2fsck.log"; die "e2fsck failed"; }
  mount -o loop,ro "$img" "$mnt"
  for f in "boot/vmlinuz-$ver" "boot/initrd.img-$ver" "boot/dtb-$ver" \
           "usr/lib/firmware/qcom/sm8150/xiaomi/nabu/adsp.mbn" \
           "usr/lib/firmware/novatek/novatek_nt36523_fw.bin"; do
    [ -e "$mnt/$f" ] || { umount "$mnt"; die "missing in rootfs: /$f"; }
  done
  grep -q "PARTLABEL=$ROOT_PART" "$mnt/etc/fstab" || { umount "$mnt"; die "fstab has no PARTLABEL=$ROOT_PART"; }
  umount "$mnt"

  log "the root filesystem driver must be reachable at boot"
  if grep -q 'ufs_qcom_op_runtime_config' "$K/System.map" 2>/dev/null; then
    log "UFS: built into the kernel (CONFIG_SCSI_UFS_QCOM=y)"
  else
    for m in proc sys dev dev/pts; do mount --bind "/$m" "$R/$m" 2>/dev/null || true; done
    chroot "$R" sh -c "lsinitramfs /boot/initrd.img-$ver" 2>/dev/null | grep -q 'ufs-qcom\|ufs_qcom' \
      || { for m in dev/pts dev sys proc; do umount "$R/$m" 2>/dev/null || true; done; die "UFS driver neither builtin nor in the initramfs"; }
    for m in dev/pts dev sys proc; do umount "$R/$m" 2>/dev/null || true; done
    log "UFS: module present in the initramfs"
  fi

  log "esp.img"
  if [ ! -f "$esp" ]; then
    log "esp.img: not part of this layout, skipping"
    log "verify: OK"
    mark_done verify
    return 0
  fi
  mount -o loop,ro "$esp" "$mnt"
  for f in "EFI/BOOT/BOOTAA64.EFI" "EFI/BOOT/grub.cfg" "Image.gz" \
           "sm8150-xiaomi-nabu.dtb" "initrd.img"; do
    [ -e "$mnt/$f" ] || { umount "$mnt"; die "missing on the ESP: /$f"; }
  done
  umount "$mnt"; rmdir "$mnt"
  log "verify: OK"
  mark_done verify
}

# ---------------------------------------------------------------- release
stage_release() {
  skip_or_run release || return 0
  local d=$OUT/$REL
  rm -rf "$d"; mkdir -p "$d"
  for img in rootfs.img esp.img boot.img; do
    if [ -f "$W/$img" ]; then cp "$W/$img" "$d/"; fi
  done
  cp "$DEBS/linux-xiaomi-nabu.deb" "$DEBS/firmware-nabu.deb" "$DEBS/alsa-nabu.deb" "$d/"
  # the build host carries the script, not the repository; copy docs if present
  for f in README.md UBUNTU-ONLY.md FIXES.md docs/INSTALL.md docs/RELEASES.md; do
    if [ -f "$ROOT/$f" ]; then cp "$ROOT/$f" "$d/"; fi
  done

  if [ -f "$W/boot.img" ]; then
    cat > "$d/flash-fastboot.sh" <<'EOF'
#!/usr/bin/env bash
# Flash Ubuntu on the Xiaomi Pad 5 with fastboot only: no TWRP, no ESP, no
# bootloader patch. The root filesystem replaces the Android userdata
# partition, so Android app data is lost; the Android system stays intact and
# `fastboot flash boot` of the Android release brings Android back.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fastboot getvar current-slot || true
fastboot erase dtbo
fastboot flash boot "$here/boot.img"
fastboot flash userdata "$here/rootfs.img"
fastboot reboot
EOF
    chmod +x "$d/flash-fastboot.sh"
  fi

  if [ -f "$W/esp.img" ]; then
    cat > "$d/flash.sh" <<'EOF'
#!/usr/bin/env bash
# Flash Ubuntu on the Xiaomi Pad 5. Run from the release folder.
# Prerequisites: unlocked bootloader, esp (FAT32, >=512 MiB) and linux (ext4)
# partitions already created from userdata, and the bootloader patch applied
# (installer_bootmanager_NOSB / TheMojoMan setup_ubuntu.sh).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fastboot flash esp   "$here/esp.img"
fastboot flash linux "$here/rootfs.img"
fastboot reboot
EOF
    chmod +x "$d/flash.sh"
  fi

  ( cd "$d" && sha256sum ./* > SHA256SUMS )
  log "release: $d"; ls -lh "$d"
  mark_done release
}
# ------------------------------------------------------------------- main
[ "$(id -u)" = 0 ] || die "run as root"
mkdir -p "$W" "$W/logs"
case "${1:-all}" in
  prepare) stage_prepare ;;
  kernel)  stage_prepare; stage_kernel ;;
  debs)    stage_debs ;;
  rootfs)  stage_rootfs ;;
  image)   stage_image ;;
  bootimg) stage_bootimg ;;
  verify)  stage_verify ;;
  release) stage_release ;;
  all)     stage_prepare; stage_kernel; stage_debs; stage_rootfs; stage_image; stage_bootimg; stage_verify; stage_release ;;
  *) die "usage: $0 {prepare|kernel|debs|rootfs|image|bootimg|verify|release|all}" ;;
esac
