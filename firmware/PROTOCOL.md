# Air75 V3 ANSI voice meter

This patch targets the 2.0.2.8 application. The two hooks start at file offsets `0x116d2` and `0x138ec`. The 692-byte addition uses the same final 4 KiB erase block as the stock image. The decoder uses existing volatile LED state. Sending level changes does not write persistent settings.

## Bluetooth LED output

Use output report 6 with Caps Lock off. For a code `n` between 0 and 111, compute the single report payload as `(((16 + n) & 126) << 1) | (n & 1)`. The resulting byte always has bit 1 clear. Payload `0xfd` is the prefix for the next extended code.

| Requested frame | Code sequence |
| --- | --- |
| Stereo, left 0–9 and right 0–10 | `11 * left + right` |
| Stereo, both at 10 | `110` |
| Stereo, left 10 and right 0–9 | `111`, then `right` |
| One pixel at index 0–19 | `111`, then `10 + index` |
| Start voice mode at height 0–10 | `111`, then `30 + height` |
| Change voice height | `30 + height` |
| End voice mode and clear bars | `0` |

Voice height zero leaves the decoder in voice mode. Send code zero before resuming stereo because the voice codes 30–40 overlap ordinary stereo commands. On reconnect or interrupted prefix, resynchronize with an ordinary indicator byte such as raw `0x00` before the next sequence. Send the original ordinary indicator state when releasing the keyboard. Hardware status effects can temporarily interrupt the display.

Indices 0–9 correspond to matrix positions 84–93, left top to bottom. Indices 10–19 correspond to positions 94–103, right top to bottom. Voice starts teal at the top and fills down through green and gold to red. Music uses the same colors starting at the bottom.

## Offline validation

Place the stock image beside these scripts as `new.bin`. The validation script writes `voice.bin` after passing its checks. No script below accesses the keyboard.

```sh
uv run --python 3.13 check.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 validate.py new.bin
uv run --python 3.13 --with unicorn==2.1.4 background.py
```
