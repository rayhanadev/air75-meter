# Air75 Meter

Turn the two sidelights on a NuPhy Air75 V3 into live audio meters. A small macOS menu bar app drives the lights over Bluetooth.

[Download for Mac](https://github.com/rayhanadev/air75-meter/releases/latest) · [Keyboard setup](docs/HARDWARE.md) · [Build from source](app/README.md)

![Music rises independently on the left and right. Both bars descend together for the microphone.](docs/meters.svg)

- **Stereo playback** follows your Mac’s audio output, including volume and mute where supported.
- **Follow microphone** switches both bars to your voice when another app uses the mic.
- **Ten color themes** change the sidelights while leaving your key backlight alone.

## Get started

You’ll need an **Air75 V3 ANSI on firmware 2.0.2.8**, an Apple silicon Mac running macOS 14.2 or later, and a USB data cable for setup.

> [!WARNING]
> The meter requires an experimental firmware patch. An interrupted update or the wrong keyboard can leave the board unusable. Back up your settings and read the [hardware guide](docs/HARDWARE.md) first.

1. Download the `arm64.zip` from [Releases](https://github.com/rayhanadev/air75-meter/releases/latest), unzip it, and move **Air75 Meter** to Applications.
2. Open the app and click the waveform in the menu bar. In **Settings → Firmware**, check the wired keyboard and install **Meter + themes**.
3. Switch back to Bluetooth, turn off Caps Lock, and play some music. Pick a palette in **Settings → Themes**.

Allow Input Monitoring for keyboard access and system audio recording for playback. Microphone access is optional. Audio is processed on your Mac and never saved.

## Contributing

Bug reports and pull requests are welcome. Start with the [Mac app](app/README.md), [firmware](firmware/README.md), or [release guide](docs/RELEASING.md). For hardware issues, include your keyboard revision, layout, firmware version, and macOS version.

## Credits and license

Built on [kbvu](https://github.com/pda/kbvu)’s audio and keyboard research, with color palettes inspired by [Keylight](https://github.com/AmoabaKelvin/keylight).

[MITNC-1.0](LICENSE). Independent of NuPhy. The original NuPhy firmware is downloaded separately and remains NuPhy’s property.
