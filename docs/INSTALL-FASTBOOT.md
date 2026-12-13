# Flashing Ubuntu with fastboot only (no TWRP)

This is the `ubuntu-nabu-26.04.1-fastboot` release: an Android boot image on the
`boot` partition and the root filesystem on `userdata`. No ESP, no GRUB, no
bootloader patch, no recovery.

**`fastboot flash userdata` erases every Android app, photo and account.** The
Android system in `super` is untouched, so Android can be restored (see the end).

## 0. Prerequisites

| Item | Check |
|---|---|
| bootloader unlocked | `fastboot getvar unlocked` → `unlocked: yes` |
| adb/fastboot | `C:\Users\Max\AppData\Local\Android\Sdk\platform-tools` on `PATH` |
| release folder | `E:\Workspace\ubuntu-touch-nabu-build\out\ubuntu-nabu-26.04.1-fastboot` |
| image intact | `certutil -hashfile rootfs.img SHA256` = `4a04078a9e5c706805aca65ad842395299c7c1ad3786657d5771ca5d06f08248` |

The folder contains `boot.img`, `rootfs.img`, the three `.deb`s, `flash-fastboot.sh`
and `SHA256SUMS`. `rootfs.img.zst` is only a compressed copy — do not flash it.

## 1. Enter fastboot

```powershell
adb devices                     # one device, "device"
adb reboot bootloader           # or: hold Volume Down + Power
fastboot devices                # one device, "fastboot"
fastboot getvar current-slot    # note it: a or b
```

## 2. Smoke test (nothing is written)

```powershell
cd E:\Workspace\ubuntu-touch-nabu-build\out\ubuntu-nabu-26.04.1-fastboot
fastboot boot boot.img
```

The image is loaded into RAM only. Because the cmdline has `console=tty0`, the
tablet screen should show the kernel log: panel, UFS, touch, USB. It will then
stop at "can't mount root" — Android's `userdata` is not ext4. **That is the
expected, successful result.** If the screen stays dark, stop here: the problem
is the kernel/DTB, not the rootfs, and nothing was written.

## 3. Flash

```powershell
fastboot erase dtbo
fastboot flash boot boot.img
fastboot flash userdata rootfs.img     # 6 GB, takes a few minutes
fastboot reboot
```

Or the same thing as one script: `.\flash-fastboot.sh` from that folder
(needs a bash shell, e.g. Git Bash or WSL).

## 4. First boot

* The kernel boots directly (no GRUB menu). Boot messages appear on screen
  because of `console=tty0`.
* Phosh starts automatically as user **`nabu`**, password **`nabu`**
  (`root` is also `nabu`). Change both: `passwd`, `sudo passwd root`.
* The desktop comes up **portrait** (the panel is portrait, there is no
  accelerometer). Rotate with `wlr-randr --output DSI-1 --transform 90`.
* The root filesystem grows to fill `userdata` on this first boot.
* Wi-Fi/Bluetooth: NetworkManager and BlueZ, no extra setup.

## 5. Waydroid (Android apps)

Already installed, but its system image is not:

```bash
sudo waydroid init                 # ~1.5 GB download
sudo systemctl enable --now waydroid-container
waydroid session start
waydroid app install myapp.apk     # or install an app store
```

`sudo waydroid init -s GAPPS` if you want Google apps (Play certification then
needs a device registration).

## 6. Going back to Android

The Android system is still in `super`; only `boot` and `userdata` were
replaced.

```powershell
# boot.img is inside part1.zip of the Android release
Expand-Archive googlebook-nabu-20261209-flathub-part1.zip -DestinationPath android
fastboot flash boot android\boot.img
fastboot erase userdata        # Android must re-encrypt it
fastboot reboot
```

If the tablet refuses to start at all, `fastboot getvar current-slot` and
`fastboot --set-active=<the other slot>` are the first things to try: the other
slot still has its own Android `boot`.

## Troubleshooting

| Symptom | Meaning |
|---|---|
| `fastboot boot` shows nothing on screen | kernel/DTB problem — do not flash; report the `fastboot` output |
| screen shows the log, then stops at root | normal for the smoke test (no ext4 on `userdata` yet) |
| boots but black screen after the log | panel driver/backlight — check `dmesg | grep -i -e panel -e mdss` |
| no touch | `dmesg | grep -i nt36523`, `ls /dev/input` |
| `fastboot flash userdata` fails near the end | USB/cable or partition too small; the image is 6 GB |
| stuck on a logo after flashing | `fastboot flash boot` again, or boot the Android `boot.img` to recover |
