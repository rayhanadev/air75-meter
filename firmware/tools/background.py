"""Check the idle background between packets and after the app releases control."""

if not __debug__:
    raise SystemExit("Firmware validation requires assertions. Run without -O.")

from itertools import product
from check import *

image = Path("voice.bin").read_bytes()
assert hashlib.sha256(image).hexdigest() == IMAGE_HASH
for interface, cleanup in product((None, 0, 2), (0, 1)):
    print("USB interface " + str(interface) if interface is not None else "Bluetooth")
    for brightness, rgb in [(26, (150, 0, 255)), (26, (0, 0, 0)), (100, (0, 0, 0))]:
        b, k = seeded_board(image, None, cleanup, interface)
        b.put(0x529, 2)
        b.put(0x52A, brightness)
        b.put(0x52F, 1)
        b.u.mem_write(RAM + 0x53C7, bytes(rgb))
        bg = bytes(v * brightness // 100 for v in rgb) * 20 if cleanup else bytes(60)

        def picture(report):
            assert b.report(report) == 0
            for t in range(4):
                d = b.frame()
                assert d[:252] == k
            return d[252:]

        assert picture(0) == bg
        for n in range(30):
            assert picture(0xFD) == bg
            output = picture((((16 + n) & 126) << 1) | (n & 1))
            assert sum(any(output[i : i + 3]) for i in range(0, 60, 3)) == (
                10 + n if n < 10 else 1
            )
        assert picture(0xFD) == bg
        for height in list(range(11)) + list(range(9, -1, -1)):
            n = 30 + height
            output = picture((((16 + n) & 126) << 1) | (n & 1))
            assert b.get(-0x418) == (0x80 if interface is None else 0xE0)
            assert output[:30] == output[30:]
            assert [any(output[i : i + 3]) for i in range(0, 30, 3)] == [
                j < height for j in range(10)
            ]
        assert picture(0x20) == bytes(60)
        assert picture(0) == bg
        for theme in range(10):
            assert picture(0xFD) == bg
            code = 16 + 41 + theme
            assert picture(((code & 126) << 1) | (code & 1)) == bg
            # Select both full bars and check the physical order reverses
            # when switching directly from playback to full voice.
            full = picture(0xFC)
            assert full[:30] == full[30:] and full != bytes(60)
            assert picture(0xFD) == bg
            flipped = b"".join(full[i : i + 3] for i in range(27, -1, -3))
            assert picture(0x70) == flipped * 2
            assert picture(0) == bg and b.get(-0x418) == 0
        print(
            "PASS interim and idle RGB",
            list(bg[:3]),
            "brightness",
            brightness,
            "cleanup",
            cleanup,
        )
