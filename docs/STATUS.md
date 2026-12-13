# Status on hardware (verified over SSH, 2026-12-10)

First boot of `ubuntu-nabu-26.04.1-fastboot` on the tablet,
kernel `6.17.0-sm8150+`, Ubuntu 26.04.1, Phosh 0.54. Everything below was read
from the running device, not assumed.

## Works

| Area | Evidence |
|---|---|
| boot / display | `DSI-1`, `1600x2560 px, 120.000000 Hz (preferred)`, physical 148x236 mm |
| touch + pen | `NVTCapacitiveTouchScreen`, `NVTCapacitivePen`; firmware reloads once per resume and succeeds |
| keyboard cover | `Xiaomi Pad Keyboard` (kbd/leds) and `Xiaomi Pad Mouse` present |
| Wi-Fi | `wld0` connected, DHCP `<tablet-lan-ip>`, `ath10k_snoc` firmware ver, board file from `firmware-nabu` |
| Bluetooth | `hci0`, rfkill unblocked, `bluetooth.service` active |
| audio out | PipeWire sink *Built-in Audio Speaker playback*, `speaker-test -D hw:0,0` drives the hardware, sound is audible (the sink ships **muted at 0.00** — unmute it) |
| microphone | PipeWire source *Built-in Audio Internal Microphones* |
| battery / charger | UPower: 83 %, discharging, 12.5 h; `idtp9418` + `pm8150b_charger` bound |
| storage | `/` on `sda31`, 106 GB, 4.0 GB used, 97 GB free — `x-systemd.growfs` expanded the 6 GB image |
| swap | zram0, zstd, 2.7 GB |
| remoteprocs | modem, cdsp and adsp all `state=running` with the nabu firmware |
| GPU | `adreno` bound; `qcom/a630_sqe.fw` loads (deferred to 10 s — the early `-2` is harmless) |
| Waydroid | `waydroid init` completed (system 1.9 GB, vendor 403 MB), `Session: RUNNING`, `Container: RUNNING`, `Vendor type: MAINLINE`, IP <container-ip>, Android apps: Files, Contacts, Recorder |

## Broken or limited

| Area | Cause |
|---|---|
| **no auto-rotate** | no accelerometer in the device tree; the only IIO devices are the three PMIC ADCs (`c440000.spmi:pmic@*/adc@3100`) |
| `hexagonrpcd.service` **failed** | `Could not attach to FastRPC node: Operation not permitted` — the ADSP's sensors protection domain is not available in mainline, so the SSC path cannot attach |
| **camera** | no mainline CAMSS support for the nabu sensors; `proyy/xiaomi-nabu-camera` replaces the kernel with its own 6.1.10 |
| touch firmware reload | `NVT-ts-spi` re-downloads `novatek_nt36523_fw.bin` after resume; it recovers but costs ~0.4 s of dead touch |
| audio volume drifts | the sink was found muted at 0.00 and moved from 0.20 to 0.14 without input; the UCM speaker device exposes no volume control, so WirePlumber's software volume is the only one |
| `pactl` missing | `pulseaudio-utils` is not installed; `wpctl` is the tool to use |

## Fixed during this session (baked into the image)

* `phosh-osk-stevia` — Phosh 0.54's OSK; `squeekboard` is the old one and is never started.
* `org.gnome.desktop.a11y.applications screen-keyboard-enabled=true` — unscoped override plus `gbos-osk-gate.service`, because an explicit dconf `false` (written by the Settings app) defeats `phosh-mobile-tweaks`' session-scoped override.
* `lock-enabled=false` + `disable-lock-screen=true` — the tablet locked after 5 minutes and asked for a password on a device with no keyboard.
* `systemd-timesyncd` + `util-linux-extra` — the RTC read 2059 and the clock was three months behind, so **every HTTPS request failed** with `certificate is not yet valid`; `waydroid init` died on exactly that.
* `gnome-keyring`, `xdg-desktop-portal-gtk`, `power-profiles-daemon`, `alsa-utils`, `libinput-tools`, `evtest`, `usbutils`, `pciutils`, `wlr-randr`, `fonts-noto-ui-core`, `file-roller`, `xdg-utils` — all dropped by `--no-install-recommends`.
