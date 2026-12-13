# Installing Ubuntu on the Xiaomi Pad 5 (`nabu`)

Two things must exist before the images in `out/ubuntu-nabu-26.04.1/` can be
flashed: **two new partitions** (`esp` and `linux`, carved out of `userdata`)
and a **patched bootloader** that is willing to boot the ESP instead of Android.
Neither is produced by this repository — the second one is a third-party binary
and cannot be.

## What you need

| File | Where | Notes |
|---|---|---|
| `rootfs.img`, `esp.img` | `out/ubuntu-nabu-26.04.1/` (this repo) | built here |
| `V4-MODDED-TWRP-LINUX.img` | `ArKT-7/twrp_device_xiaomi_nabu`, release `mod_linux` | recovery that can see the internal disk and run a shell |
| `setup_ubuntu.sh` | `TheMojoMan/xiaomi-nabu` | creates `esp` + `linux` from `userdata` |
| `installer_bootmanager_NOSB.zip` | `TheMojoMan/xiaomi-nabu` (or `rodriguezst/nabu-dualboot-img`) | patches ABL to offer/boot Linux |

`rootfs.img` is 6 GiB and grows on first boot (`x-systemd.growfs` in `fstab`),
so the `linux` partition can be larger. `esp.img` is 512 MiB and must fit the
partition you create.

## Order of operations

```bash
# 1. boot the modded recovery (does not touch anything yet)
fastboot boot V4-MODDED-TWRP-LINUX.img

# 2. create the partitions from the recovery shell.
#    setup_ubuntu.sh does the sgdisk work; read it before running it.
#    It shrinks/erases userdata -> ALL ANDROID DATA IS LOST.

# 3. flash the two images
fastboot flash esp   esp.img
fastboot flash linux rootfs.img

# 4. patch the bootloader so it can start GRUB from the ESP
#    (from recovery, flash installer_bootmanager_NOSB.zip)
```

`flash.sh` in the release folder does step 3 only — the partition layout must
already exist.

## First boot

* GRUB shows one entry, **Ubuntu 26.04.1 (Xiaomi Pad 5)**, with
  `root=PARTLABEL=linux ro quiet console=tty0 fw_devlink=permissive`.
* Autologin as **nabu** (password `nabu`, also the `root` password). Change
  both: `passwd`, `sudo passwd root`.
* The desktop comes up **portrait**, because the panel is portrait and there is
  no accelerometer to rotate it. `wlr-randr --output DSI-1 --transform 90`
  rotates the output; touch input needs the matching
  `LIBINPUT_CALIBRATION_MATRIX` if you keep it that way.
* zram gives you a swap device of `min(ram/2, 4096)` MB with zstd.
* Wi-Fi/Bluetooth come up through NetworkManager/BlueZ; the firmware the kernel
  asks for is in `firmware-nabu`.

## Going back to Android

The Android `super` partition was never touched, so Android still boots if the
bootloader patch offers it. A full return is the Android release from
`gbos-nabu-build` (a clean install wipes `userdata`, which now also removes
`esp` and `linux`).

## What is not here

* **No camera.** `proyy/xiaomi-nabu-camera` installs its own 6.1.10 kernel as a
  second boot entry — it is not a patch to this 6.17 kernel.
* **No auto-rotate** (no accelerometer in the device tree).
* **No hardware video decode** unless you add `CFM880/nabu-iris`.
* **Audio is partial**: one speaker is silent and loud passages distort — the
  pmOS known issues, not a packaging bug.
