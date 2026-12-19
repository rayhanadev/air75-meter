# Air75 V3 hardware guide

**Only the NuPhy Air75 V3 ANSI running the exact 2.0.2.8 application has been tested.** Independent LEDs require the [firmware patch](../firmware/sidelights.S). Installing Air75 Meter leaves the keyboard firmware unchanged. Both stock and patched keyboards report 2.0.2.8.

On the test keyboard, all 6,500 blocks passed device verification. The tester saw music rise from the bottom and the microphone display fill from the top. See the [Bluetooth protocol](../firmware/PROTOCOL.md) for LED order and commands.

## Set up a patched keyboard

1. In wired mode, use Keylight to set **Side lights** to **Static** with RGB `[0, 0, 0]`. Keep brightness above zero. The test setup used 100%. Black prevents the background color from flashing between packets. Zero brightness also hides the meter.
2. Switch to Bluetooth and turn off Caps Lock. Pairing and battery indicators can temporarily override the meter.
3. To check the bars without using audio, pause Air75 Meter and run `swift checks/voice-test.swift` from the repository root. Both bars should fill downward twice, then upward. Resume the app afterward.

## Reproduce and check the image

Use macOS with LLVM supporting RISC-V, uv, Python 3.13 and Rust. The repository contains no NuPhy binaries. The commands below fetch the stock image and dependencies, then run offline checks without opening the keyboard. Start at the repository root.

```sh
cd firmware
curl --fail --location --output stock.zip \
  https://cdn.nuphy.io/image/2026/12/08/6a5d5d6ec8404eb99d687fc1b65043cd.zip
unzip -p stock.zip Air75V3_ANSI_v2.0.2.8_20261130.bin > new.bin
uv run --python 3.13 check.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 validate.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 background.py
cd ../usb
cargo build --locked --bin airvoice
./target/debug/airvoice
```

Stop if any check fails. The emulator validates startup, all 121 stereo pairs, all 11 microphone heights and indicator handling. Running `airvoice` without arguments checks the two image hashes and transfer packets. Keep the resulting executable local because it embeds both images.

## USB preflight and recovery

**Flashing the wrong image or interrupting a write can disable the keyboard.** Export a settings backup, quit Air75 Meter and Keylight, close NuPhyIO and connect only the target keyboard directly by USB in wired mode. Keep power and USB connected throughout any update.

The [experimental updater](../usb/src/bin/airvoice.rs) is deliberately locked to the original test port at macOS USB location `0x01100000`. A matching location alone cannot establish compatibility. From `usb/`, run `./target/debug/airvoice --check-usb` for a non-flashing check of the device identity, port, version and 104 LEDs. Stop on any mismatch.

On the original test setup, `--install-voice-meter` writes the patched application and `--restore-stock` writes the original 2.0.2.8 application. Neither restores personal settings. The separate `--recover-stock-from-updater` path requires a keyboard already in updater mode and skips the normal firmware preflight. Recovery remains unverified on hardware.

For an official restore, quit the meter and Keylight, connect in wired mode and use [NuPhyIO](https://drive.nuphy.io/) to install the official Air75 V3 ANSI firmware. Wait for the keyboard to restart. This replaces the meter patch. If NuPhyIO cannot recognize the keyboard, [contact NuPhy support](https://helpcenter.nuphy.com/?lang=en&variant=standard).

Paul Annesley’s [kbvu firmware notes](https://github.com/pda/kbvu/blob/1665af784f96757b579cea54a6dd2f71ec090606/docs/firmware-patch.md) informed the USB protocol. The app adapts the kbvu audio tap under its [MIT license](../app/LICENSE-kbvu.txt).
