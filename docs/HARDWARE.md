# Keyboard setup

Air75 Meter supports the **NuPhy Air75 V3 ANSI** with the **2.0.2.8** application. The meter needs a one-time wired firmware installation. After that, playback, microphone levels and theme changes use Bluetooth.

> [!WARNING]
> This is an experimental, unofficial modification. The wrong firmware or a disconnected cable can disable the keyboard. Confirm your model and physical layout before continuing. Do not use an Air75 V1 or V2, an ISO or JIS model, or a different firmware version.

## Before installing

1. Check the model and layout on the keyboard or its packaging. ANSI has a horizontal Enter key and a long left Shift. USB identification alone cannot establish the physical layout.
2. Use [NuPhyIO](https://drive.nuphy.io/) to export a settings backup. Save any custom lighting profiles separately. The installer replaces the application firmware and does not back up your keymaps or macros.
3. Close NuPhyIO, Keylight and other keyboard utilities. Connect only the target keyboard directly to your Mac with a USB data cable. Select wired mode and keep the Mac powered.

## Install the meter

1. Open **Air75 Meter → Settings → Firmware** and select **Meter + themes**.
2. Leave **Download from NuPhy** selected or choose the unmodified [2.0.2.8 ZIP](https://cdn.nuphy.io/image/2026/12/08/6a5d5d6ec8404eb99d687fc1b65043cd.zip) or the original `.bin` inside it.
3. Click **Check keyboard**. The app checks the USB identity, firmware version and LED count, then verifies the image and applies the patch in memory. This step does not flash the keyboard. Stop if any check fails.
4. Confirm your layout and backup, then choose **Install meter firmware**. Keep the same port, cable and mode until verification finishes and the keyboard restarts. Both the original and modified firmware report 2.0.2.8.
5. Switch to Bluetooth, select your paired slot and turn off Caps Lock. Allow Input Monitoring and system audio access when prompted. Start playback and pick a palette in **Settings → Themes**. Use **Test colors** for a short preview even when playback is silent.

If you already have an earlier meter patch, install the current **Meter + themes** version once to enable color switching. Choosing a theme after that requires no USB connection or firmware writes.

## Troubleshooting

- **Bars stay dark.** Check that the meter is running, the Mac is playing through an unmuted output and the side brightness is above zero. Pairing and battery indicators can take priority. Quit and reopen the app after changing permissions.
- **An old color flashes between frames.** In wired mode, set the side lights to Static with RGB `0, 0, 0` in [Keylight](https://github.com/AmoabaKelvin/keylight). Leave brightness above zero. Return to Bluetooth.
- **The app says “Mic idle.”** Turn on **Settings → Meter → Follow microphone**, then start a call or dictate a sentence. Check **System Settings → Privacy & Security → Microphone** if access is blocked. In v1.3.2 and earlier, the app using the microphone must use the Mac’s default input. Starting with v1.3.3, Air75 Meter follows the physical microphone that app uses and shows its name in Meter settings.
- **The microphone stays active.** An app can hold the microphone open even when muted. Turn off **Follow microphone** in Meter settings to return to playback.

## Remove the patch

On a working keyboard, repeat the wired steps with **NuPhy original** and choose **Restore NuPhy firmware**. That restores the original 2.0.2.8 application. Restore personal settings from your backup if needed.

If the keyboard no longer starts normally, the app cannot run its USB checks. Use [NuPhyIO](https://drive.nuphy.io/) for an official restore if the board is recognized, or [contact NuPhy support](https://helpcenter.nuphy.com/). Do not force an image intended for another board.

Developers can review the [patch and verification tools](../firmware/README.md).
