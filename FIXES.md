# Ubuntu 26.04.1 on nabu — what is broken and how to fix it

State of each subsystem on the standalone Ubuntu build (mainline 6.11 kernel,
UEFI/GRUB boot). Nothing here is inherited from the Ubuntu Touch port: that one
runs a 4.14 vendor kernel and the Android HALs, this one runs mainline drivers
only. The UT notes are in [`docs/UBUNTU-TOUCH.md`](docs/UBUNTU-TOUCH.md).

## Works

Screen (1600×2560, 60 Hz), touch, pen with pressure, Wi-Fi (`ath10k` WCN3990),
Bluetooth (`hci_uart` + `qca` firmware), GPU (Adreno 640 via `msm`/freedreno,
Turnip for Vulkan), one speaker, microphone, USB-C, flashlight, keyboard cover
as a plain USB keyboard.

## Broken

### Camera

The mainline CAMSS driver for SM8150 does not drive the nabu sensors
(`ov8856` front, `ov13b10` rear, `cn3927` AF) — there is no media graph to open,
so `libcamera`/PipeWire see nothing.

Fix path: `proyy/xiaomi-nabu-camera` is the only working camera on this tablet,
and it is **not** a patch to this kernel — the release ships a complete
`6.1.10-nabu-camera3` kernel, DTB and 661 modules as `nabu-camera_1.2.0-3_arm64.deb`,
installed as a *separate boot entry* that its installer makes the default. It
also carries a private libcamera/IPA, a camera service and a "Pad 相机" app
(front OV8856 8 MP, rear OV13B10 + CN3927 AF 13 MP, flash, ~30/54 fps preview).

So the choice is explicit: **6.17 mainline (this image, no camera)** or
**their 6.1.10 kernel (camera, older mainline)**. Do not mix kernels, DTBs or
modules. To go back: `sudo nabu-camera-restore-kernel`, reboot, then
`sudo apt remove nabu-camera`.

Upstream CAMSS for SM8150 is progressing but for other sensors
(`andrew/6.16-cameras` adds `imx363`/`ov7251` on `flame`), so nabu's sensors are
still not covered there. The Android-side evidence (sensor wiring, CAMSS
topology) is in `gbos-nabu-build/docs/CAMERA.md`.

### Accelerometer / auto-rotate

No accelerometer node is wired in `sm8150-xiaomi-nabu.dts`, and the SSC
(SLPI) sensors are not reachable from mainline. The screen does not rotate.

Verified on the device: the only IIO devices are the three PMIC ADCs
(`c440000.spmi:pmic@0|2|4:adc@3100`) — no motion sensor at all.

Fix path: add the `lsm6dso`/`bmi` node the vendor DTB uses to the nabu DTS, or
use the SSC remoteproc + `hexagonrpc`/`qrtr` userspace path the Android build
already builds (`scripts/prepare-features.sh` in `gbos-nabu-build`). Then
`iio-sensor-proxy` gives Phosh the orientation.

Upstream work: the `sm8150-mainline/linux` branch `andrew/6.16-sensors` is where
SM8150 sensor support is being brought up; it is a development branch, not a
release, and nothing nabu-specific is in it yet.

### `hexagonrpcd` fails: sensors daemon cannot attach

```
hexagonrpcd[728]: Could not attach to FastRPC node: Operation not permitted
hexagonrpcd.service: Main process exited, code=exited, status=4/NOPERMISSION
```

The unit itself is fine (it has `DeviceAllow=/dev/fastrpc-*`, and the nodes are
`fastrpc:fastrpc 660`). What fails is the FastRPC `INIT_ATTACH_SNS` ioctl: the
ADSP is running, but the **sensors protection domain is not present** in
mainline, so the attach is refused. It is the same limitation as the missing
accelerometer, seen from userspace.

Fix path: nothing to do in packaging — either the sensors PD appears in the
kernel (see `andrew/6.16-sensors`), or the daemon stays failed. Cosmetic only;
it does not affect anything else.

### Touch stops for a moment after resume

On resume the `nt36xxx` driver re-downloads `novatek/novatek_nt36523_fw.bin`:

```
[NVT-ts-spi] update_firmware_request 302: filename is novatek/novatek_nt36523_fw.bin
[NVT-ts-spi] nvt_check_fw_reset_state 537: error, retry=11, ...
[NVT-ts-spi] nvt_update_firmware 821: Update firmware success! <483294 us>
```

It retries up to 51 times before succeeding, so touch is dead for roughly
0.4 s after each resume (and the retry storm is why `dmesg` looks alarming).
The firmware file is at the name the driver asks for, so this is the driver's
reset sequence, not a packaging error.

Fix path: none known from userspace. If it becomes annoying, the panel/TS reset
handling in the 6.17 tree is the place to look.

### Second speaker / audio level

The right speaker stays silent and the left one distorts at high volume. The
CS35L41 amplifiers are on I²S/TDM and need the correct UCM sequence plus a
`SOF`/`Q6` topology; the mainline `sm8150` audio path is partial.

Fix path: `alsa-xiaomi-nabu` (UCM2 `Xiaomi Pad 5.conf` + `HiFi.conf`) is
installed; verify with `alsamixer -c 0` and `speaker-test`. The pmOS device
package's UCM is the reference. Distortion is a gain issue in the same file.

### Hardware video decode

Without `CFM880/nabu-iris` everything decodes on the CPU: 1080p in a browser
drops frames and heats the tablet.

Fix path: `CFM880/nabu-iris` (Qualcomm Iris/Venus firmware + kernel overlay +
userspace tarball) — install on top of this rootfs, then check
`vainfo`/`vdpauinfo` and that `venus` loaded.

## Unknown / not yet tested

| Item | First check | Fix path |
|---|---|---|
| Suspend | `systemctl suspend`, watch `dmesg` for RPMh/AOSS | the vendor cmdline disables low-power modes (`lpm_levels.sleep_disabled=1`); this kernel does not pass it, so it may just work — measure drain over a night |
| Bluetooth audio (A2DP) | `bluetoothctl` + `pactl list sinks` | needs WirePlumber's bluez monitor and the `qca` firmware; the Android build proved the chip works with `hci_uart` + `qca/crbtfw32.tlv` |
| Stylus pressure in apps | `libinput debug-events` | `NVTCapacitivePen` is present and enumerated; pressure handling inside apps is untested |
| UFS stability | `cat /sys/class/block/*/device/model` | some Samsung UFS parts crash under this kernel (pmOS warning); `0001-HACK-slow-down-ufs.patch` from `TheMojoMan/xiaomi-nabu` is the mitigation |

## Known issues with a workaround

| Issue | Workaround | Real fix |
|---|---|---|
| Screen stays at 60 Hz | accept it | panel mode in the DTS |
| Waydroid (if installed) needs binder + user namespaces | the `nabu-6.11` kernel has `ANDROID_BINDER_IPC`, `USER_NS`, `PID_NS`; install `waydroid` from the Ubuntu archive | nothing, it should work |
| Clock wrong before the first network | `systemctl restart systemd-timesyncd` | `fake-hwclock` + a saved clock across boots |
| `fastboot flash` of the rootfs is slow | flash `rootfs.img` uncompressed, or sparse it with `img2simg` | — |
