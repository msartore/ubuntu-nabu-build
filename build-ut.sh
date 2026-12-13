#!/usr/bin/env bash
# Linux side of the tablet: Ubuntu Touch 24.04 (Halium 13) + Waydroid.
#
#   build-ut.sh prepare   clone the port and its kernel under upstream/
#   build-ut.sh kernel    kernel + boot images + device tarball (needs no ROMs)
#   build-ut.sh rootfs    Ubuntu Touch rootfs from the port's ota (UBports)
#   build-ut.sh release   installer + recovery zips (needs the ArrowOS vendor and
#                         the HyperOS VNDK v30 APEX, see release/make-release.sh)
#
# The upstream repos are pinned by commit below; upstream/ and the build
# trees are gitignored. See README.md for why this port.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
UP=$ROOT/upstream
UT=$UP/ubuntu-touch-xiaomi-nabu
KERNEL=$UP/linux-android-xiaomi-nabu
UT_REPO=https://github.com/Giovix64/ubuntu-touch-xiaomi-nabu
UT_COMMIT=efcd14e
KERNEL_REPO=https://github.com/Giovix64/linux-android-xiaomi-nabu
KERNEL_BRANCH=halium-13.0
KERNEL_COMMIT=e83f78baf

log()  { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m!! %s\033[0m\n' "$*" >&2; exit 1; }

prepare() {
  need git
  mkdir -p "$UP"
  if [ ! -d "$UT/.git" ]; then
    log "clone ubuntu-touch-xiaomi-nabu ($UT_COMMIT)"
    git clone --depth 1 "$UT_REPO" "$UT"
  fi
  git -C "$UT" rev-parse --short HEAD | grep -q "^$UT_COMMIT" || \
    log "warning: UT is at $(git -C "$UT" rev-parse --short HEAD), pinned $UT_COMMIT"
  if [ ! -d "$KERNEL/.git" ]; then
    log "clone the halium-13.0 kernel ($KERNEL_COMMIT)"
    git clone --depth 1 -b "$KERNEL_BRANCH" "$KERNEL_REPO" "$KERNEL"
  fi
  git -C "$KERNEL" rev-parse --short HEAD | grep -q "^$KERNEL_COMMIT" || \
    log "warning: kernel is at $(git -C "$KERNEL" rev-parse --short HEAD), pinned $KERNEL_COMMIT"
  log "port at $UT"
  log "kernel at $KERNEL (the Halium tools clone their own copy in workdir/)"
}

need() { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }

kernel() {
  [ -d "$UT" ] || die "run 'build-ut.sh prepare' first"
  log "kernel + boot images + device tarball (Halium adaptation tools)"
  ( cd "$UT" && ./build.sh -b workdir )
  log "outputs: $UT/out (boot.img, vendor_boot.img, device_nabu.tar.xz)"
  ls -l "$UT/out" 2>/dev/null || true
}

rootfs() {
  [ -f "$UT/out/device_nabu.tar.xz" ] || die "run 'build-ut.sh kernel' first"
  cd "$UT"
  log "fake OTA from the device tarball"
  ./build/prepare-fake-ota.sh out/device_nabu.tar.xz ota
  tools/fetch-clicks.py || log "fetch-clicks failed (OpenStore list), continuing"
  log "Ubuntu Touch rootfs (downloads from UBports, needs root for the loop image)"
  sudo ./build/system-image-from-ota.sh ota/ubuntu_command images
  sudo NABU_PROFILE=public tools/finalize-rootfs.sh images/rootfs.img
}

release() {
  cd "$UT"
  [ -f images/rootfs.img ] || die "run 'build-ut.sh rootfs' first"
  [ -d "$ROOT/downloads/arrowos/img" ] || \
    die "missing $ROOT/downloads/arrowos/img (vendor-fs.img odm-fs.img vbmeta.img vbmeta_system.img from ArrowOS 13.1)"
  [ -f rootfs-overlay/usr/share/nabu/com.android.vndk.v30.apex ] || \
    die "missing rootfs-overlay/usr/share/nabu/com.android.vndk.v30.apex (extract it from the HyperOS fastboot ROM)"
  log "installer + recovery zips"
  ARROW="$ROOT/downloads/arrowos/img" ROOTFS="$UT/images/rootfs.img" release/make-release.sh
  ls -lh release/dist | tail -5
}

case "${1:-}" in
  prepare) prepare ;;
  kernel)  kernel ;;
  rootfs)  rootfs ;;
  release) release ;;
  *) sed -n '2,14p' "$0"; exit 1 ;;
esac
