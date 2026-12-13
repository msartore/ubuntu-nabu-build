# Ubuntu on the Xiaomi Pad 5 (`nabu`) — no Android underneath

A real Ubuntu arm64 system on the tablet: **UEFI + GRUB** boot, a mainline
6.17 kernel with the nabu patches, an Ubuntu 26.04.1 LTS (resolute) rootfs and a
touch-first Phosh session. No Halium, no stock HyperOS `system`/`vendor`, no
Android container underneath — the only Android left on the device is whatever
you keep on the untouched `super` partition for dual-boot.

| Product | Boot | Android underneath | Where |
|---|---|---|---|
| **Ubuntu 26.04.1 (this repo)** | UEFI + GRUB on `esp` + `linux` partitions | **none** | `README.md`, `UBUNTU-ONLY.md` |
| Ubuntu Touch 24.04 (Halium 13) | Android `boot`/`super` | HyperOS `vendor`/`odm` + 4.14 vendor kernel | [`docs/UBUNTU-TOUCH.md`](docs/UBUNTU-TOUCH.md) |

The Ubuntu Touch port was built here earlier and published; it is kept as
history and because its hardware notes are still useful. The product this
repository builds now is the first row.

## How it boots

The Pad 5 does not boot Linux from Android's `boot.img`. Every working
Ubuntu/Debian/Arch port for this tablet (`TheMojoMan/xiaomi-nabu`,
`map220v/ubuntu-xiaomi-nabu`, `nabu-alarm/installation-guide`) uses the same
shape:

```
userdata  ->  esp    FAT32   ~512 MB   GRUB EFI + kernel + initrd + dtb
              linux  ext4    the rest  Ubuntu root filesystem
```

* `ABL` (the Xiaomi bootloader) is patched to offer a boot menu / boot the ESP
  (`installer_bootmanager_NOSB.zip`, `rodriguezst/nabu-dualboot-img`). This is a
  **third-party binary** — it cannot be built from source here.
* GRUB (arm64-efi) loads `Image.gz` + `sm8150-xiaomi-nabu.dtb` + initrd from the
  ESP and boots the `linux` partition by `PARTLABEL`.
* Creating those two partitions consumes `userdata` — **data is lost** on the
  first install. `super` is untouched, so Android stays bootable.

## What it is made of (all from source, except the bootloader patch)

| Layer | Choice | Source |
|---|---|---|
| kernel | **Linux 6.17** + nabu patches, `defconfig` + `sm8150.config` → `Image.gz`, `sm8150-xiaomi-nabu.dtb`, modules | `sm8150-mainline/linux` (gitlab.com), branch **`sm8150/6.17`**, GPL-2.0 |
| rootfs | **Ubuntu 26.04.1 LTS** arm64 — the official `ubuntu-base-26.04.1-base-arm64` tarball + `ports.ubuntu.com` | Ubuntu archive |
| session | **Phosh 0.54** (`phosh` + `phoc` + `squeekboard` + `phosh-mobile-settings`), touch-first, in resolute `universe` | Ubuntu archive |
| services | NetworkManager, PipeWire 1.6 + WirePlumber, BlueZ 5.85, OpenSSH, zram (systemd-zram-generator, half of the 6 GB) | Ubuntu archive |
| modem/ADSP glue | `rmtfs`, `protection-domain-mapper`, `tqftpserv`, `qrtr-tools`, `hexagonrpcd` — **all in resolute `universe`**, so no external debs | Ubuntu archive |
| firmware | `firmware-nabu`: the pmOS `firmware-xiaomi-nabu` blobs (`adsp`/`cdsp`/`modem`/`venus`/`wlanmdsp`, `a640_zap`, `qca` BT, Novatek touch), minus whatever `linux-firmware` already ships | pmOS package |
| audio | `alsa-nabu`: UCM2 `Xiaomi/nabu/HiFi.conf` + `conf.d/sm8150` | `map220v/ubuntu-xiaomi-nabu` |
| boot | GRUB arm64-efi on a FAT32 `esp`, `fstab` by `PARTLABEL` | built here |
| rootfs image | ext4, 4096-byte blocks (UFS sector size) | built here |
| apps | Epiphany (GNOME Web, a real deb — `firefox` in 26.04 is a snap stub), Files, Image Viewer, Text Editor, Calculator, System Monitor, Evince | Ubuntu archive |

Add-ons that build on this layout:

| Repo | Adds |
|---|---|
| `proyy/xiaomi-nabu-camera` | camera (OV8856 front, OV13B10 rear, CN3927 AF) kernel patches + a `.deb` for Ubuntu 26.04.1 |
| `CFM880/nabu-iris` | hardware video decode (Qualcomm Iris/Venus) |
| `ticlnxcat-mobian/{alsa-ucm-conf-sm8150,firmware-sm8150}` | Debian packaging of the audio UCM and firmware |

## Build

Everything runs on a Linux host (the VPS); the heavy inputs are cloned, not
stored here (`upstream/` is gitignored).

```bash
bash build-ubuntu.sh prepare   # clone kernel + packaging, fetch the ubuntu-base tarball
bash build-ubuntu.sh kernel    # defconfig + sm8150.config -> Image.gz, dtb, modules
bash build-ubuntu.sh debs      # linux-xiaomi-nabu + firmware-nabu + alsa-nabu .debs
bash build-ubuntu.sh rootfs    # ubuntu-base 26.04.1 + Phosh + the nabu debs
bash build-ubuntu.sh image     # rootfs.img (ext4, 4096) + esp.img (FAT32 + GRUB)
bash build-ubuntu.sh release   # out/<release>/ + SHA256SUMS + flash script
```

Each stage is idempotent and marked in `work/.done-<stage>`; `FORCE=1` redoes
one. The kernel stage needs `clang`, `lld`, `pahole`, `libelf-dev`, `zlib1g-dev`
and about 25 GB; the rootfs stage needs `qemu-aarch64-static` (arm64 packages
installed under emulation) and `mkfs.vfat`.

Why the official base tarball instead of `debootstrap`: the host is Ubuntu
24.04, whose `debootstrap` has no `resolute` script, and the tarball is the
release's own rootfs (35 MB) — the same thing `debootstrap` would assemble.

## Install

```bash
# from the tablet's fastboot (Volume Down + Power)
fastboot flash boot  <modded-TWRP or the installer boot image>   # repartition step
# then, from the installer shell / TWRP:
#   sgdisk --new esp,linux ...  (setup_ubuntu.sh does this)
fastboot flash esp    esp.img
fastboot flash linux  rootfs.img
```

The exact commands depend on which installer you use; `setup_ubuntu.sh` from
`TheMojoMan/xiaomi-nabu` creates `esp`/`linux` from `userdata` and installs the
bootloader patch. `build-ubuntu.sh release` writes a `flash.sh` with the two
`fastboot flash` lines for the images it produced.

## Honest expectations

* **Camera** — the mainline kernel has no working CAMSS path for this SoC; use
  `proyy/xiaomi-nabu-camera` (vendor sensor drivers on top of this kernel).
  Without it, no camera at all.
* **Accelerometer / auto-rotate** — not wired in the nabu device tree; the
  screen does not rotate by itself.
* **Audio** — one speaker is silent and the sound distorts at high volume
  (pmOS known issues; UCM + CS35L41 amplifier limits).
* **UFS** — some tablets carry Samsung UFS parts that crash under this kernel;
  check `cat /sys/class/block/*/device/model` (pmOS warning).
* **Pen, touch, screen, Wi-Fi, Bluetooth, GPU, flashlight** work.
* Phosh on 1600×2560 is usable but not a desktop replacement; GNOME is heavier
  on this GPU, and there is no working hardware video decode without
  `CFM880/nabu-iris`.

## Status

| Piece | State |
|---|---|
| kernel | **built**: `6.17.0-sm8150+` from `sm8150/6.17` (`c340f8ec4`) |
| debs | `linux-xiaomi-nabu.deb` 40 MB, `firmware-nabu.deb` 14 MB, `alsa-nabu.deb` |
| rootfs | **built**: Ubuntu 26.04.1 + Phosh 0.54 + apps, 3.0 GB |
| images | **built and verified**: `rootfs.img` 6.0 GiB, `esp.img` 512 MiB |
| release | `out/ubuntu-nabu-26.04.1/` + `SHA256SUMS` — see [`docs/RELEASES.md`](docs/RELEASES.md) |
| on hardware | not flashed yet |

Details and the open decisions: [`UBUNTU-ONLY.md`](UBUNTU-ONLY.md). What is
broken and why: [`FIXES.md`](FIXES.md).

Hardware matrix verified on the tablet (what works, what does not, and why):
[`docs/STATUS.md`](docs/STATUS.md)

How to install — two paths, pick one:

* **fastboot only** (no TWRP, no ESP, no bootloader patch):
  [`docs/INSTALL-FASTBOOT.md`](docs/INSTALL-FASTBOOT.md)
* **UEFI + GRUB** (needs repartitioning and the ABL patch):
  [`docs/INSTALL.md`](docs/INSTALL.md)

