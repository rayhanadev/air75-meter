# Air75 V3 ANSI meter protocol

This patch targets the 2.0.2.8 application. The renderer, Bluetooth and USB hooks start at file offsets `0x116d2`, `0x138ec` and `0x1cab8` respectively. The 1,216-byte addition uses the same final 4 KiB erase block as the stock image. The decoder uses existing volatile LED state. Sending level changes does not write persistent settings.

## LED output

| Connection | HID output report | macOS buffer |
| --- | --- | --- |
| Wired USB | Unnumbered, report ID 0 | `[payload]` |
| Bluetooth LE | Report ID 6 | `[6, payload]` |

On USB, use the boot keyboard interface (0). When another utility owns it, the matching control interface (2) reaches the same one-byte HID `SET_REPORT` handler. The app checks each report descriptor and keeps the separate 64-byte configuration interface free for the installer. Only Bluetooth supports reading the indicator report back.

Prefer the live Bluetooth service while both connections are present. USB can enumerate during charging even when the renderer is in Bluetooth mode. Reset the decoder on a new connection, then send the theme and a full frame. While Caps Lock is on, send only the ordinary indicator state. The 2.4 GHz receiver path masks off the upper three bits and cannot carry these commands unchanged.

## Encoding

With Caps Lock off, both connections use the same payload. For a code `n` between 0 and 111, compute the single report payload as `(((16 + n) & 126) << 1) | (n & 1)`. The resulting byte always has bit 1 clear. Payload `0xfd` is the prefix for the next extended code.

| Requested frame | Code sequence |
| --- | --- |
| Stereo, left 0–9 and right 0–10 | `11 * left + right` |
| Stereo, both at 10 | `110` |
| Stereo, left 10 and right 0–9 | `111`, then `right` |
| One pixel at index 0–19 | `111`, then `10 + index` |
| Start voice mode at height 0–10 | `111`, then `30 + height` |
| Change voice height | `30 + height` |
| Select a theme | `111`, then `41 + theme ID`, then a complete level frame |
| End voice mode and clear bars | `0` |

Voice height zero leaves the decoder in voice mode. Send code zero before resuming stereo because the voice codes 30–40 overlap ordinary stereo commands. On reconnect or interrupted prefix, resynchronize with an ordinary indicator byte such as raw `0x00` before the next sequence. Send the original ordinary indicator state when releasing the keyboard. Hardware status effects can temporarily interrupt the display.

Indices 0–9 correspond to matrix positions 84–93, left top to bottom. Indices 10–19 correspond to positions 94–103, right top to bottom. Music uses the palette from the bottom up. Voice uses it from the top down.

## Themes

IDs 0 through 9 select Classic, Sunset, Vignette, Dusk, Spectrum, Spotlight, Amber, Aurora, Raycast Red and Ember in that order. Each row in [palettes.inc](src/palettes.inc) contains ten RGB triples, from quiet to loud. The firmware scales channels by the side brightness and leaves key LEDs alone.

Selection is volatile. A theme command exits microphone mode, so follow it with a full level sequence including any required prefix. Ordinary indicator reports, including Caps Lock, reset the theme to Classic. Reapply a non-default theme on reconnect and after an indicator reset.

See [offline validation](README.md) for the emulator and packet tests.
