"""Check settled side-light render output before, between and after the two LED packets."""

from check import *

image = Path("voice.bin").read_bytes()
assert (
    hashlib.sha256(image).hexdigest()
    == "b3f6723e3e1aba8e62b38f6d33448c8058fda4d3a52961008d880e64d292f663"
)
for cleanup in (0, 1):
    for brightness, rgb in [(26, (150, 0, 255)), (26, (0, 0, 0)), (100, (0, 0, 0))]:
        b, k = seeded_board(image, None, cleanup)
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
            assert b.get(-0x418) == 0x80
            assert output[:30] == output[30:]
            assert [any(output[i : i + 3]) for i in range(0, 30, 3)] == [
                j < height for j in range(10)
            ]
        assert picture(0x20) == bytes(60)
        assert picture(0) == bg
        print(
            "PASS interim and idle RGB",
            list(bg[:3]),
            "brightness",
            brightness,
            "cleanup",
            cleanup,
        )
