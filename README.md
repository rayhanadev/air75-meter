# Air75 Meter

[![macOS CI](https://github.com/rayhanadev/air75-meter/actions/workflows/ci.yml/badge.svg)](https://github.com/rayhanadev/air75-meter/actions/workflows/ci.yml)

A macOS menu bar app that turns the two LED strips on a NuPhy Air75 V3 into stereo meters over Bluetooth.

Music rises from the bottom. When another app uses your microphone, both bars fill from the top with your voice level. Closing the controls keeps the meter running.

![Stereo playback grows from the bottom. The microphone fills both bars from the top.](docs/meters.svg)

**Requires Apple silicon, macOS 14.2 or later, and an Air75 V3 ANSI with the matching firmware patch.** The app and firmware are experimental. The app never installs firmware, and the source tree contains no NuPhy binaries.

## Build

With Xcode or its command line tools installed, run these commands at the root of the repository.

```sh
bash test.sh
bash app/build.sh "$PWD/build/Air75 Meter.app"
```

Move the resulting app to Applications. Open it and click the waveform icon in the menu bar. Select **Open at Login** to start silently each time you sign in.

## Tune the bars

With **Auto range for music** on, the app learns the loudest moments over about ten seconds. The same curve applies to both channels, so stereo differences stay visible. **Music trim** adjusts the display. Raise it if strong beats rarely light the tenth LED, or lower it if the bars stay red. Turn off Auto range for a fixed sensitivity scale.

Each channel uses K-weighting and a fast 25 ms RMS envelope. The app then applies the default device’s reported output gain. Mute and zero volume clear the music bars immediately. External amplifier controls and headphone sensitivity can affect perceived loudness independently of the Mac.

**Follow microphone** adds an independent mic sensitivity control. **Smooth transitions** lets one meter recede before the other grows in the opposite direction. The full handoff takes about 0.4 seconds. A traditional [VU meter](https://aes.org/resources/audio-topics/loudness-project/learn-more/) responds over about 300 ms. This display keeps a faster response during music and uses the slower motion when sources change.

## Permissions

- **Input Monitoring** lets macOS open the Bluetooth keyboard interface. The app checks Caps Lock and uses LED output report 6. It registers no keyboard event listeners.
- **System Audio Recording Only** supplies the default playback stream. Stereo levels are measured on this Mac.
- **Microphone** is optional. Turn on **Follow microphone** to request access when another process uses the default physical input. The app uses the input queue’s level meter. An app’s own mute button may leave its input stream open.

Air75 Meter does not save audio or transmit it over the network. Only LED commands go to the keyboard.

## Hardware

Start with the [hardware guide](docs/HARDWARE.md). See the [Bluetooth protocol and offline firmware checks](firmware/PROTOCOL.md). The two instruction changes and added renderer target the exact NuPhy Air75 V3 ANSI 2.0.2.8 application. The keyboard reports the same version after patching. Using the wrong image or interrupting an update can disable the keyboard.

## Development

[macOS CI](.github/workflows/ci.yml) runs offline tests and creates an ad hoc build on pushes to `main` and pull requests. To distribute the app, use [the release guide](docs/RELEASING.md). A maintainer can export a Developer ID build from a Mac signed in to Xcode, notarize it with a Keychain profile, and attach the verified archives to a draft release. The optional GitHub Actions workflow uses a team App Store Connect API key for the same process.

## Credits

The Core Audio tap adapts Paul Annesley’s [kbvu](https://github.com/pda/kbvu) under its [MIT license](app/LICENSE-kbvu.txt). His [Air75 firmware notes](https://github.com/pda/kbvu/blob/1665af784f96757b579cea54a6dd2f71ec090606/docs/firmware-patch.md) informed the hardware work. The K-weighting parameters follow [libebur128](https://github.com/jiixyj/libebur128/blob/master/ebur128/ebur128.c).

[MITNC-1.0](LICENSE) covers the original code in this project. NuPhy retains its rights to the factory firmware. This project is independent of NuPhy.
