# Air75 Meter

A macOS menu bar app that turns the two LED strips on a NuPhy Air75 V3 into stereo meters over Bluetooth.

Music rises from the bottom. When another app uses your microphone, both bars fill from the top with your voice level. Closing the controls keeps the meter running.

**Requires Apple silicon, macOS 14.2 or later, and an Air75 V3 ANSI with the matching firmware patch.** The app and firmware are experimental. The app never installs firmware, and the source tree contains no NuPhy binaries.

## Build

With Xcode or its command line tools installed, run these commands at the root of the repository.

```sh
bash test.sh
bash app/build.sh "$PWD/build/Air75 Meter.app"
```

Move the resulting app to Applications. Open it and click the waveform icon in the menu bar. Select **Open at Login** to start silently each time you sign in.

## Permissions

- **Input Monitoring** lets macOS open the Bluetooth keyboard interface. The app checks Caps Lock and uses LED output report 6. It registers no keyboard event listeners.
- **System Audio Recording Only** supplies the default playback stream. Stereo levels are measured on this Mac.
- **Microphone** is optional. Turn on **Follow microphone** to request access when another process uses the default physical input. The app uses the input queue’s level meter. An app’s own mute button may leave its input stream open.

Air75 Meter does not save audio or transmit it over the network. Only LED commands go to the keyboard.

## Hardware

See the [Bluetooth protocol and offline firmware checks](firmware/PROTOCOL.md). The two instruction changes and added renderer target the exact NuPhy Air75 V3 ANSI 2.0.2.8 application. The keyboard reports the same version after patching. Using the wrong image or interrupting an update can disable the keyboard.

## Credits

The Core Audio tap adapts Paul Annesley’s [kbvu](https://github.com/pda/kbvu) under its [MIT license](app/LICENSE-kbvu.txt). His [Air75 firmware notes](https://github.com/pda/kbvu/blob/1665af784f96757b579cea54a6dd2f71ec090606/docs/firmware-patch.md) informed the hardware work. The K-weighting parameters follow [libebur128](https://github.com/jiixyj/libebur128/blob/master/ebur128/ebur128.c).

[MITNC-1.0](LICENSE) covers the original code in this project. NuPhy retains its rights to the factory firmware. This project is independent of NuPhy.
