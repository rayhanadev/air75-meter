# Air75 V3 firmware

For installation and recovery, use the [hardware guide](../docs/HARDWARE.md). This directory contains the source of the meter patch and its tests. NuPhy firmware images are excluded from the repository and the release assets.

| Path | Purpose |
| --- | --- |
| [src](src) | RISC-V overlay and the shared RGB table for ten themes |
| [tools](tools) | Image validation, emulator tests and Swift patch export |
| [usb](usb) | Rust static library used by the Mac installer |
| [PROTOCOL.md](PROTOCOL.md) | USB and Bluetooth report encoding and LED order |

## Reproduce the image

Use LLVM with RISC-V support, `uv`, Python 3.13 and Rust 1.85 or later on macOS. Run these commands from the repository root. They download the stock image and dependencies. No step opens the keyboard or writes to it.

```sh
set -eu
cd firmware
curl --fail --location --output stock.zip \
  https://cdn.nuphy.io/image/2026/12/08/6a5d5d6ec8404eb99d687fc1b65043cd.zip
unzip -p stock.zip Air75V3_ANSI_v2.0.2.8_20261130.bin > new.bin
uv run --python 3.13 tools/check.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 tools/validate.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 tools/background.py
uv run --python 3.13 tools/export-patch.py
AIR75_STOCK="$PWD/new.bin" AIR75_PATCHED="$PWD/voice.bin" \
  cargo test --locked --manifest-path usb/Cargo.toml --lib -- --include-ignored
```

| Image | SHA-256 |
| --- | --- |
| NuPhy 2.0.2.8 ANSI, `new.bin` | `a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0` |
| Meter with themes, `voice.bin` | `4ed004a0f2468bf064327294ac96409dae6a2105e6184f31e1961d7a93c5942d` |

The emulator checks boot initialization, register preservation, stereo and microphone frames, theme changes and status indicator priority. It exercises both USB control interfaces and switches between USB and Bluetooth in both directions. These tests stop at the LED buffer. The installer tests use simulated USB replies. The app requires a successful wired check, confirms the device again on the same port and verifies the image before erasing. It cannot independently verify the installed firmware’s full hash or distinguish every physical layout.

The [Swift loader](../app/Sources/FirmwareImage.swift) includes only the patch. `tools/export-patch.py --write` regenerates those bytes after review. The assembly, patched image and USB verification pins must agree.

The [kbvu firmware notes](https://github.com/pda/kbvu/blob/1665af784f96757b579cea54a6dd2f71ec090606/docs/firmware-patch.md) informed the protocol. See the [USB notices](usb/NOTICE.txt) for dependency licenses.
