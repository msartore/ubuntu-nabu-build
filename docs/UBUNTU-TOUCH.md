# Ubuntu Touch 24.04 (Halium 13) — the earlier Linux product

Built and published from this repository on 2026-12-09, before the pivot to a
standalone Ubuntu. It is **Ubuntu on top of an invisible Android 13 base**: the
boot images are Android `boot`/`vendor_boot`, the hardware comes from the stock
HyperOS `vendor`/`odm` partitions and a 4.14 vendor kernel. That is why it is no
longer the goal here — but it boots, it is tested, and its hardware notes still
apply to any Linux on this tablet.

## The two upstream links are one project

| Repository | What it actually is |
|---|---|
| `Giovix64/linux-android-xiaomi-nabu` | the **kernel** (Linux 4.14, branch `halium-13.0`, Droidian/ArrowOS 13.1 base + a few patches: binder with AppArmor, `waitid(P_PIDFD)`, `clone(CLONE_PIDFD)`, keyboard-cover hall sensor, squashfs for snaps). Not a distribution. |
| `Giovix64/ubuntu-touch-xiaomi-nabu` | the **distribution**: Ubuntu Touch 24.04 (Halium 13) for `nabu` — `deviceinfo`, Halium overlay, `rootfs-overlay` (pen bridge, Wi-Fi, VNDK 30 mount, userdata growth, Waydroid), tooling and installers. |

There is no "kernel vs distro" choice: you need both. What the port adds over a
bare Ubuntu is Waydroid (GPU-accelerated Android apps, preinstalled) and the
Halium plumbing that makes the Android vendor blobs usable.

## Build inputs

The UT tree is small; the heavy inputs are outside git:

| Input | Where from | Size |
|---|---|---|
| `halium-generic-adaptation-build-tools` | `gitlab.com/ubports/porting/community-ports/...` (cloned by `build.sh`) | small |
| kernel `halium-13.0` | `Giovix64/linux-android-xiaomi-nabu` (cloned by the Halium tools) | ~1.4 GB shallow |
| Clang `android12L-gsi` `r416183b` | AOSP prebuilts (downloaded by the tools) | ~1 GB |
| Ubuntu Touch 24.04 rootfs | UBports system-image servers, via `prepare-fake-ota.sh` + `system-image-from-ota.sh` | ~2–3 GB |
| `rootfs-overlay/usr/share/nabu/com.android.vndk.v30.apex` | **HyperOS fastboot ROM** (the vendor's VNDK 30) | ROM ~5 GB |
| `downloads/arrowos/img/{vendor-fs,odm-fs,vbmeta,vbmeta_system}.img` | **ArrowOS 13.1** zip (vendor/odm the port boots against) | ROM ~1.5 GB |

`make-release.sh` refuses to run without those last three. The VNDK v30 APEX and
the ArrowOS vendor/odm are proprietary files extracted from public ROMs — they
are **not** stored in git, here or upstream.

## Build

```bash
bash build-ut.sh prepare     # clones the port + kernel into upstream
bash build-ut.sh kernel      # ./build.sh -b workdir  -> out/ + device tarball
```

The remaining stages of the port's own README (rootfs, finalize, release) need
the ROM inputs above; `build-ut.sh` runs them when they are present:

```bash
build/prepare-fake-ota.sh out/device_nabu.tar.xz ota
tools/fetch-clicks.py
sudo ./build/system-image-from-ota.sh ota/ubuntu_command images
sudo NABU_PROFILE=public tools/finalize-rootfs.sh images/rootfs.img
release/make-release.sh                      # installer + recovery zips in release/dist/
```

## Built (2026-12-09)

All stages ran on the VPS after the Android trees were removed (182 GB → 63 GB
used). The two heavy ROM inputs were taken from the port's own published
installer (the ArrowOS `vendor`/`odm` and the HyperOS VNDK v30 APEX are
proprietary blobs with no source either way):

```
kernel    halium-13.0 @ e83f78baf, clang r416183b
          boot.img 134 MB (AVB, header v3), vendor_boot.img 100 MB (stock DTB),
          device_nabu.tar.xz 19 MB
rootfs    Ubuntu Touch 24.04 from UBports, NABU_PROFILE=public, overlay applied,
          e2fsck clean; VNDK v30 APEX (110 MB) added
release   ubuntu-touch-nabu-20261209-installer.zip  1,866,241,889 B  53e6b0ff…
          ubuntu-touch-nabu-20261209-recovery.zip   2,082,896,684 B  8fe8fdd3…
          + 24 image files verified against images/SHA256SUMS
          + kernel-patches/ (6 patches: halium.config, binder+AppArmor,
            waitid(P_PIDFD), CLONE_PIDFD, keyboard hall sensor, squashfs)
```

Published as a **pre-release** (never flashed):
<https://github.com/msartore/gbos-nabu-build/releases/tag/ubuntu-touch-nabu-20261209>

Two build-step notes: `make-release.sh` ends with `git format-patch
5c0466e98..HEAD` on the kernel, which needs a non-shallow clone (a `--depth 1`
clone fails *after* the zips are produced — the only missing output is
`kernel-patches/`); and the installer's `userdata.*.img` chunks are full-size
Android sparse images that must be merged by parsing their chunk headers
(`simg2img` + byte-OR corrupts them), which is how the ArrowOS images and the
VNDK APEX were recovered.

## What is broken and how to fix it

The port's own status matrix (from its README) plus, for each item, the cause and
the fix path.

### Cameras and flashlight

Why: not a kernel limitation. The 4.14 vendor kernel **does** contain the
Qualcomm camera stack — `drivers/media/platform/msm/camera_v2` (Spectra) with
`CONFIG_SPECTRA_CAMERA=y` and `CONFIG_MSM_CAMCC_SM8150=y` — and the ArrowOS vendor
partition ships the HAL (`android.hardware.camera.provider@2.4-service_64`,
`camera.qcom.so`, `camera.device@3.4-impl.so`, …). Ubuntu Touch has no camera
driver of its own: on Halium it talks to that **Android camera HAL** inside the
LXC container through `droidmedia` / `qtubuntu-camera`. So the missing piece is
the container side — the Android `cameraserver`/provider actually running and
being reachable, the VNDK 30 runtime the HAL needs (mounted by `vndk30.conf`),
`vndservicemanager`, and `/dev/video*`/`/dev/media*` visibility (the port ships
`rootfs-overlay/etc/udev/rules.d/70-nabu.rules` and
`overlay/system/lib/udev/rules.d/70-android.rules`).

How to attack it, in order:
1. Inside UT, get the Android side: `adb connect 127.0.0.1:5039` (Halium exposes
   the container's adbd), then `adb shell service list | grep -i camera` and
   `adb logcat -b all | grep -i camera`.
2. If the provider is not running, it is an init/SELinux problem in the vendor
   partition — the port mounts the vendor partition read-only, so the fix is an
   `overlay/` file (Halium overlay-store can only *replace* existing files).
3. If the provider runs but `droidmedia` gets no frames, check the
   `droidmedia` camera test and `camera-app` logs; the sensor drivers are the
   vendor's (`ov8856`, `ov13b10`, `cn3927`) and the media graph must be the
   vendor one (`/dev/media*` from `camera_v2`), not mainline CAMSS.
4. `docs/CAMERA.md` in `gbos-nabu-build` documents the sensors and the CAMSS
   media graph mapped on the mainline kernel — useful to read the vendor graph,
   even though UT does not use the mainline libcamera path.

Effort: days, on-device debugging; nothing to rebuild until the cause is known.

### Not tested by the author

| Item | Cause / first check | Fix path |
|---|---|---|
| Bluetooth | UT uses BlueZ + `bluebinder` → the Android BT HAL; nothing starts it | enable `bluebinder`, check `hci_uart`+`btqca` and `qca/crbtfw32.tlv` in the vendor (the Android build proved the chip works with exactly that), then `bluetoothctl` |
| Microphone | PulseAudio `droid` module + WCD9340 over ADSP; route never exercised | `pactl list sources short`, check the `audio.primary` input port in the container |
| 120 Hz | the panel mode comes from the **stock DTB** in `vendor_boot`; Mir/Lomiri picks 60 | add the 120 Hz mode to the DTB (the Android DTB has it) or force the output mode in Mir |
| Suspend / battery | the vendor cmdline carries `lpm_levels.sleep_disabled=1` | drop the flag, `systemctl suspend`, watch `dmesg` for RPMh/AOSS and the ADSP collapsing |
| Keyboard-cover keys | hall sensor polarity fixed, key map missing | udev `hwdb` entry for the cover's input device |

### Known issues with a workaround

| Issue | Workaround | Real fix |
|---|---|---|
| Snaps that need device access must use `--devmode` | install with `--devmode`/`--classic` | the 4.14 kernel lacks BPF device cgroups (Linux 4.15+); a backport is possible but large |
| X11 apps render without GPU and lose touch on the right side in landscape | prefer Wayland-native apps, or rotate the Xwayland output | Lomiri/XWayland bug: the X screen follows the portrait panel |
| Waydroid window may not come to the front | open "Waydroid" first | Waydroid launcher bug |
| Clock wrong until the first network connection | `systemd-timesyncd` after the first connection | add `fake-hwclock` and save the clock across boots |

### What transfers to the Ubuntu-only build

* The BT chip recipe (`hci_uart` + `qca` firmware + one power-up only).
* The audio topology (CS35L41 speakers via I²S/TDM, WCD9340 mic over SLIMbus)
  and the fact that the ADSP needs its SLIMbus QMI to answer.
* The touch firmware (`novatek/nt36523.bin`) is already in the ArrowOS vendor.
* The panel's 120 Hz mode and the display init (0.4.35 display GDSC work) live in
  the *Android* kernel; Halium 4.14 uses the vendor's own display driver.
* `docs/CAMERA.md` (`gbos-nabu-build`) for the sensor/CAMSS topology.
