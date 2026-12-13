# Releases

Built on the VPS (`/opt/gbos/ubuntu`), gated by `build-ubuntu.sh verify` before
anything is published.

## `ubuntu-nabu-26.04.1` (2026-12-09)

First image of the Ubuntu-only product: UEFI + GRUB, no Android underneath.

| Piece | Value |
|---|---|
| kernel | `6.17.0-sm8150+` from `sm8150-mainline/linux`, branch `sm8150/6.17` (`c340f8ec4`, 2025-11-13), defconfig + `sm8150.config` |
| rootfs | Ubuntu 26.04.1 LTS arm64 (`ubuntu-base-26.04.1`), Phosh 0.54, PipeWire 1.6, BlueZ 5.85 |
| extras | rmtfs / protection-domain-mapper / tqftpserv / qrtr-tools / hexagonrpcd, zram (zstd, `min(ram/2,4096)`), Epiphany + Files + Image Viewer + Text Editor + Calculator + System Monitor + Evince, `wlr-randr` |
| boot | GRUB arm64-efi (`--removable`), `root=PARTLABEL=linux ro quiet console=tty0 fw_devlink=permissive` |

| Asset | Size | SHA-256 |
|---|---|---|
| `rootfs.img` | 6.0 GiB (ext4, 4096-byte blocks, `x-systemd.growfs`) | `90a5f069cde1cea776fdb46bbaa2db92a23934e16e45153086fb24161e7992c5` |
| `esp.img` | 512 MiB (FAT32, GRUB + kernel + dtb + initrd) | `28fd07fcecd11622d5e366b9ca618e4dd91706e45864aee8002eb35d04f09c5a` |
| `linux-xiaomi-nabu.deb` | 40 MB | `7022acd8a4017a7cd7049b2d59fa9eb60d405136b0bee006b0655c460b0ba8e9` |
| `firmware-nabu.deb` | 14 MB | `a54e8f638a95f535c1117d8d0bb656fca0c4c85d2084a9ac4d2d5425316e4e70` |
| `alsa-nabu.deb` | 1.5 KB | `f507eb311e6bb1f2e76cfcccb3daff2d504a209aeb4158afede8eeea5d323b67` |
| `flash.sh` | 448 B | `8b1c0284be8d4333f9f6c867da488867552aef0f9a71f381d229d7d8a0ad1ff9` |

### What `verify` checked

* `Image.gz` is valid gzip; the DTB starts with `d00dfeed`.
* `e2fsck -fn rootfs.img` clean.
* `/boot/vmlinuz-6.17.0-sm8150+`, `/boot/initrd.img-6.17.0-sm8150+`,
  `/boot/dtb-6.17.0-sm8150+` present.
* `adsp.mbn` and `novatek_nt36523_fw.bin` present at the names the DT asks for.
* `fstab` has `PARTLABEL=linux`.
* UFS is builtin (`CONFIG_SCSI_UFS_QCOM=y`, `ufs_qcom_op_runtime_config` in
  `System.map`), so root can be mounted without an initrd; ext4 is builtin too.
* ESP carries `EFI/BOOT/BOOTAA64.EFI`, `EFI/BOOT/grub.cfg`, `Image.gz`,
  `sm8150-xiaomi-nabu.dtb`, `initrd.img`.

### Not flashed yet

Nothing here has run on the tablet. The install needs `esp`+`linux` partitions
carved out of `userdata` and the ABL patch — see [`INSTALL.md`](INSTALL.md).
Expected first-boot issues are listed in [`FIXES.md`](FIXES.md) (no camera, no
auto-rotate, one speaker silent, portrait desktop).

## `ubuntu-nabu-26.04.1-fastboot` (2026-12-09)

Same rootfs, different boot: **fastboot only** — no TWRP, no ESP, no GRUB, no
bootloader patch. The kernel, DTB and initramfs are packed into an Android
**boot image v2** (v2 because the kernel is built without
`CONFIG_ARM64_APPENDED_DTB`, so the DTB needs its own section), and the root
filesystem goes on the existing `userdata` partition. This is how postmarketOS
boots this tablet.

| Asset | Size | SHA-256 |
|---|---|---|
| `boot.img` | 36 MB (v2, kernel 13.3 MB + initrd 23.7 MB + dtb 107 KB) | `4f46960f33a80823de2dce4494a3b57e96cd4d897052de04cf65a3b413591268` |
| `rootfs.img` | 6.0 GiB, `fstab` = `PARTLABEL=userdata /` | `01411d552fdfa8f386c84a21a9224df07c6c2de3d30f6d588bc8762aeb1e4c14` |
| `flash-fastboot.sh` | 518 B | `4ec2c97959c2b8f0a50b31ad16f5d8555872b839416d13585c4feb972f988d7b` |
| `linux-xiaomi-nabu.deb` | 40 MB (binderfs kernel) | `7a31aaa242ee47babe55b641753c9a50b4ddad31a7bb354db34f05982f1f9f3d` |`n| `firmware-nabu.deb`, `alsa-nabu.deb` | unchanged | `a54e8f63…`, `b61ef7c3…` |

`boot.img` cmdline: `root=PARTLABEL=userdata ro quiet console=tty0
console=ttyMSM0,115200 fw_devlink=permissive` — `console=tty0` puts the kernel
log on the tablet screen, which doubles as the smoke test.

The image also carries what `--no-install-recommends` had dropped: `phosh-osk-stevia`
(the OSK Phosh 0.54 actually launches — without it there is no virtual keyboard at
all), `phosh-mobile-tweaks`, `gnome-keyring`, `xdg-desktop-portal-gtk`,
`power-profiles-daemon`, `alsa-utils`, `libinput-tools`, `evtest`, `usbutils`,
`pciutils`, `wlr-randr`, `fonts-noto-ui-core`, `file-roller`, `xdg-utils`.
`squeekboard` (the old OSK) is purged.

Waydroid: the kernel has `CONFIG_ANDROID_BINDERFS=y` and the image carries
`waydroid 1.6.3` + `libgbinder` + `python3-gbinder` from `repo.waydro.id`
(`resolute` tree, arm64). `waydroid init` still has to fetch its system image
(~1.5 GB) on the tablet.

Flashing wipes `userdata` (Android app data). The Android system in `super` is
untouched; `fastboot flash boot` with the Android release's `boot.img` brings
Android back, followed by a `userdata` wipe.

Both layouts are built from the same tree: `GBOS_ROOT_PART=linux` +
`GBOS_RELEASE=ubuntu-nabu-26.04.1` for UEFI/GRUB, `GBOS_ROOT_PART=userdata` +
`GBOS_RELEASE=ubuntu-nabu-26.04.1-fastboot` for this one.