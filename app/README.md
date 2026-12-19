# Mac app

The menu bar panel shows the active connection, a live preview, pause and resume, and a shortcut to the selected theme. Switching between USB and Bluetooth on the keyboard automatically moves the meter to the new connection. Open Settings with **⌘,** while the controls are active.

| Tab | Controls |
| --- | --- |
| Meter | Automatic range, playback trim, microphone sensitivity, smooth handoff |
| Themes | Ten color palettes for the two bars |
| Firmware | USB checks, installation and factory firmware restoration |
| General | Open at login, permission shortcuts and app version |

## Build and test

Use an Apple silicon Mac with Xcode, Python 3.9 or newer, and Rust 1.85 or newer with Cargo. From the repository root, run

```sh
bash app/test.sh
bash app/build.sh "$PWD/build/Air75 Meter.app"
```

The test suite uses synthetic audio and simulated USB replies. Cargo fetches pinned dependencies on the first build. There is no need to connect a keyboard for these tests. The build uses an ad hoc signature by default. Set `AIR75_SIGN_IDENTITY` to a local signing identity to keep a consistent development signature across rebuilds. See the [release guide](../docs/RELEASING.md) for distribution.

## How it works

[Sources](Sources) contains the SwiftUI views, Core Audio tap, and LED controls for USB and Bluetooth. [Tests](Tests) covers signal processing, meter packets, switching connections, Caps Lock, firmware verification and installer behavior. The build links the [USB updater](../firmware/usb) directly into the app.

Playback uses a short, frequency-weighted RMS measurement and the selected output’s reported gain and mute state. Automatic range learns loud sections over several seconds. Turn it off for a fixed scale. Click a dB value to restore zero trim. A hardware volume knob outside macOS can change what you hear without moving the bars.

Muting playback or setting volume to zero stops the audio response immediately. Each bar falls from its current height to zero in under half a second. Unmute or raise the volume from zero and the bars ease back to live levels in about 0.2 seconds, just as they do when the microphone turns off. If you unmute early, each bar starts from its current height.

**Follow microphone** uses the physical input another app has opened. For example, a dictation app can use the built-in microphone while your headset remains the default. If several inputs are active, the meter keeps the one it’s following. When starting, it prefers the default if it’s in use. It returns to playback when the last supported input closes. An app’s internal mute button can leave its input open.

## Privacy and credits

The app sends LED reports and checks the Caps Lock flag. It does not register a keystroke listener. No audio is saved or sent over the network. The firmware installer can fetch a pinned ZIP from NuPhy when you check a wired keyboard. You can also select a local file.

The Core Audio tap adapts Paul Annesley’s [kbvu](https://github.com/pda/kbvu) under its [MIT license](Resources/LICENSE-kbvu.txt). The K-weighting parameters follow [libebur128](https://github.com/jiixyj/libebur128/blob/master/ebur128/ebur128.c). Several themes adapt Kelvin Amoaba’s [Keylight palettes](https://github.com/AmoabaKelvin/keylight/blob/177bd6fb06fa7dd4f42191bc24b2d59cb30ed470/src/lib/shapes.ts) under its [MIT license](Resources/LICENSE-Keylight.txt). See the [USB dependency notices](../firmware/usb/NOTICE.txt).
