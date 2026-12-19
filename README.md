# Air75 Meter

Air75 Meter turns the two sidelights on a **NuPhy Air75 V3** into live audio meters. The Mac menu bar app follows your keyboard automatically when you switch between wired USB and Bluetooth.

[Download for Mac](https://github.com/rayhanadev/air75-meter/releases/latest) · [Setup and recovery](docs/HARDWARE.md) · [Build from source](app/README.md)

![The top corners of an Air75 V3, with both sidelights enlarged. Music rises independently on the left and right. Voice fills both lights from the top.](docs/meters.svg)

*The large bars are close-ups of the two sidelights. The keys keep their usual backlight.*

- **Stereo playback** lights each side from the bottom up. The left light follows the left audio channel and the right follows the right. Both fade out on mute and ease back in on unmute.
- **Microphone** mode makes both sides fill from the top as you speak. Turn on **Settings → Meter → Follow microphone** to switch automatically during calls or dictation.
- **Themes** change the colors of both lights. Try one of ten palettes under **Settings → Themes**, then click **Test colors** to preview it without playing audio.

## Getting started

You need an **Air75 V3 with an ANSI layout and firmware 2.0.2.8**, an Apple silicon Mac running macOS 14.2 or later, and a USB data cable for the one-time firmware installation.

> [!WARNING]
> This is an unofficial, experimental firmware patch. Installing it on the wrong keyboard or interrupting the update can leave the keyboard unusable. Check the model and layout, back up your settings, and read the [hardware guide](docs/HARDWARE.md) before flashing.

1. Download the `arm64.zip` from the [latest release](https://github.com/rayhanadev/air75-meter/releases/latest). Unzip it, move **Air75 Meter** to Applications, and open it.
2. Connect the keyboard by USB in wired mode. Click the waveform in the menu bar and open **Settings → Firmware**. Select **Air75 Meter** and follow the [installation steps](docs/HARDWARE.md#install-the-meter).
3. Stay wired or switch to a paired Bluetooth slot with **Fn + 1**, **Fn + 2**, or **Fn + 3**. Turn off Caps Lock and play a song.

The menu bar panel shows the active connection. Caps Lock pauses both meters so the keyboard can show its usual indicator. Turn it off to resume. The 2.4 GHz receiver is currently unsupported.

## Permissions

macOS requires **Input Monitoring** to access the keyboard’s LED controls and **System Audio Recording** to measure playback. **Microphone** access is optional. Air75 Meter processes levels on your Mac, saves no audio, and never reads your keystrokes.

## Contributing

[Issues](https://github.com/rayhanadev/air75-meter/issues) and pull requests are welcome. For keyboard issues, include your model, layout, firmware version, and macOS version.

[Mac app](app/README.md) · [Firmware](firmware/README.md) · [Releasing](docs/RELEASING.md)

## Credits and license

Built on [kbvu](https://github.com/pda/kbvu)’s audio and keyboard research, with palettes inspired by [Keylight](https://github.com/AmoabaKelvin/keylight).

[MITNC-1.0](LICENSE). Independent of NuPhy. The original NuPhy firmware is downloaded separately and remains NuPhy’s property.
