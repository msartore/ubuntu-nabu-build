# Ubuntu only (no Android underneath)

Goal: an **Ubuntu arm64** system on the Pad 5 that boots **without** any Android
`system`/`vendor` underneath — no Halium, no stock HyperOS, no Waydroid. This is
a different product from the Ubuntu Touch port ([`docs/UBUNTU-TOUCH.md`](docs/UBUNTU-TOUCH.md)),
which is Ubuntu *on top of* an invisible Android 13 base.

## Why it is possible at all

Mainline Linux runs on this tablet, so the drivers exist in GPL source:
`map220v/sm8150-mainline` (branch `nabu-6.11`) is the kernel the community's
Ubuntu images boot, built from `defconfig` + `sm8150.config` with
`aarch64-linux-gnu-`. It provides screen, touch, pen, GPU (freedreno/Turnip),
Wi-Fi, Bluetooth, USB-C and the ADSP audio path. Camera and the accelerometer are
*not* in mainline for SM8150 — they are add-ons (see below).

## The boot architecture (this is the part that matters)

The Pad 5 does **not** boot Linux from Android's `boot.img`. Every working
Ubuntu/Debian/Arch port for this tablet uses the same shape — `esp` + `linux`
partitions carved out of `userdata`, GRUB in the ESP, and a patched bootloader:

```
userdata  ->  esp    FAT32   ~512 MB   GRUB arm64-efi, Image.gz, dtb, initrd
              linux  ext4    the rest  Ubuntu root filesystem
```

| Reference | What it proves |
|---|---|
| `TheMojoMan/xiaomi-nabu` (71★, 2026-04) | Ubuntu 26.04 image for nabu, `efi.tar`, `setup_ubuntu.sh` (creates the partitions from TWRP), `installer_bootmanager_NOSB.zip` (patches ABL), modded TWRP. Dual-boot with Android. |
| `map220v/ubuntu-xiaomi-nabu` (30★) | the reproducible recipe: kernel from `sm8150-mainline` → `linux-xiaomi-nabu.deb`; rootfs from ubuntu-base → 6 GB ext4 → chroot (GNOME) + `rmtfs`, `protection-domain-mapper`, `tqftpserv` + `grub-efi-arm64`; fstab `PARTLABEL=linux` / `PARTLABEL=esp`. |
| `nabu-alarm/installation-guide` | Arch Linux on the same layout (`recovery.img` + `uefi-installer.zip`). |

An earlier attempt here booted the postmarketOS kernel (`soc/qualcomm-sm8150/linux`
`v7.0.0-sm8150`) through an Android `boot.img`. It builds and it is a valid pmOS
path, but it is **not** how Ubuntu runs on this device: pmOS's `mkbootimg` boot
chain and its `userdata` rootfs are a different product, and the camera/Iris
add-ons assume the UEFI layout. The pmOS kernel and config are still a useful
fallback (and its `device-xiaomi-nabu` files document the hardware), but the
build here targets UEFI + GRUB.

## What "only Ubuntu" is made of

| Layer | Choice | Source |
|---|---|---|
| kernel | `nabu-6.11` + `sm8150.config` → `Image.gz`, `sm8150-xiaomi-nabu.dtb`, modules | `map220v/sm8150-mainline` (GPL-2.0) |
| rootfs | **Ubuntu 26.04.1 LTS arm64** (official `ubuntu-base` tarball, `ports.ubuntu.com`) | Ubuntu archive |
| session | **Phosh 0.54** (`phosh` + `phoc` + `squeekboard` + `phosh-mobile-settings`), touch-first, resolute `universe` | Ubuntu archive |
| services | NetworkManager, PipeWire 1.6 + WirePlumber, BlueZ, OpenSSH | Ubuntu archive |
| modem/ADSP glue | `rmtfs`, `protection-domain-mapper`, `tqftpserv`, `qrtr-tools`, `hexagonrpcd` — packaged in resolute `universe`, nothing external | Ubuntu archive |
| firmware | `firmware-nabu` (pmOS `firmware-xiaomi-nabu` blobs, filtered against `linux-firmware`) | pmOS package |
| audio | `alsa-nabu`: UCM2 `Xiaomi/nabu/HiFi.conf` + `conf.d/sm8150` | `map220v/ubuntu-xiaomi-nabu` |
| boot | GRUB arm64-efi on a FAT32 `esp`; `fstab` by `PARTLABEL` | built here |
| rootfs image | ext4, 4096-byte blocks (UFS sector size) | built here |
| Android apps | **none** (Waydroid optional: the kernel has binder + namespaces) | — |

Add-ons, applied on top of the image:

| Repo | Adds |
|---|---|
| `proyy/xiaomi-nabu-camera` | camera: OV8856 front, OV13B10 rear, CN3927 AF — kernel patches + `.deb` for Ubuntu 26.04.1 ARM64 on this UEFI layout |
| `CFM880/nabu-iris` | hardware video decode (Iris/Venus) |
| `ticlnxcat-mobian/{alsa-ucm-conf-sm8150,firmware-sm8150}` | Debian packaging of the UCM and firmware |

## Install shape

```
fastboot boot  V4-MODDED-TWRP-LINUX.img          # or the installer boot image
# in TWRP: setup_ubuntu.sh  -> creates esp + linux from userdata, writes GRUB
fastboot flash esp   esp.img
fastboot flash linux rootfs.img
```

## Honest expectations

* No Android apps, no Lomiri, no Waydroid by default: a pure Ubuntu tablet.
* Camera needs `proyy/xiaomi-nabu-camera`; without it there is none.
* No accelerometer → **no auto-rotate**.
* Audio is partial (one speaker silent, distortion at high volume).
* Some tablets carry Samsung UFS parts that crash under this kernel (pmOS
  warning); `0001-HACK-slow-down-ufs.patch` is the mitigation.
* Phosh on 1600×2560 is usable but not a desktop replacement.
* **Repartitioning erases `userdata`.** `super` is untouched, so Android stays
  bootable if you keep it.
* The bootloader patch (`installer_bootmanager_NOSB`) is a **third-party binary**;
  it cannot be built from source. Everything else is built here.

## Status

* kernel: building on the VPS (`/opt/gbos/ubuntu`, `nabu-6.11`).
* rootfs: Ubuntu 26.04.1 base + Phosh 0.54, assembled by `build-ubuntu.sh rootfs`.
* packaging (`linux-xiaomi-nabu`, `firmware-nabu`, `alsa-nabu`), `esp.img` and the
  release folder: `build-ubuntu.sh debs|image|release`.


## What the other ports taught us (and what we took)

| Finding | Source | Taken? |
|---|---|---|
| Kernel upstream moved on: `sm8150/6.17` (2025-11-13) carries the UFS reset hack, the lid-GPIO `wakeup-source` fix, the `idtp9418` charger driver, `SND_SEQUENCER`, and already contains the `ath10k: shutdown driver when hardware is unreliable` revert that Wi-Fi needs | `sm8150-mainline/linux` | **yes** — the default branch here |
| `fw_devlink=permissive` on the kernel cmdline | `TheMojoMan/xiaomi-nabu` | **yes** |
| zram sized for the 6 GB of RAM | `TheMojoMan/xiaomi-nabu` | **yes** — `systemd-zram-generator`, `min(ram/2, 4096)` zstd |
| UFS capped at 201.5 MHz instead of 300 MHz for Samsung UFS parts that crash | `TheMojoMan/xiaomi-nabu` | **opt-in** — `GBOS_UFS_SLOWDOWN=1` |
| Boot a UKI (`ukify`: kernel + dtb + cmdline in one `.efi`) and rebuild it from a dpkg postinst on kernel upgrades | `TheMojoMan/xiaomi-nabu` | not yet — GRUB with separate files also boots through the ABL patch; UKI is the cleaner path if kernel updates ever ship as packages |
| Camera ships as its **own 6.1.10 kernel** (`6.1.10-nabu-camera3`) with DTB and 661 modules, installed as a separate boot entry | `proyy/xiaomi-nabu-camera` | no — mutually exclusive with 6.17; see `FIXES.md` |
| Mainline CAMSS for SM8150 exists, but for other devices' sensors (`imx363`, `ov7251` on `flame`); sensors work lives on a branch, not a release | `sm8150-mainline/linux`, branches `andrew/6.16-cameras`, `andrew/6.16-sensors` | no — worth watching |
| Iris/Venus video decode targets kernel baseline `5181e135` (6.14.11) and is built through the `nabu-main` unified builder | `CFM880/nabu-iris` | later, if wanted |
| The `sm8150/6.17` tip adds `sm8150-xiaomi-raphael.dts`, which **does not compile** (`Label or path ipa not found`), so `make dtbs` fails on an unrelated device | observed here, 2026-12-09 | **yes** — the build comments that entry out and builds `sm8150-xiaomi-nabu.dtb` explicitly |