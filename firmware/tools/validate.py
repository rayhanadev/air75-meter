"""Compare the exact themed meter image with stock in the RV32IMC emulator."""

if not __debug__:
    raise SystemExit("Firmware validation requires assertions. Run without -O.")
from itertools import product
from check import *
from unicorn import UC_HOOK_MEM_WRITE
from unicorn.riscv_const import UC_RISCV_REG_TP as TP

firmware = read_file(Path(sys.argv[1]))
ov = assemble()
image = bytearray(firmware)
for offset in HOOKS:
    image[offset : offset + 4] = ov[offset : offset + 4]
image = bytes(image) + ov[END:]
assert len(image) == END + TAIL_SIZE and hashlib.sha256(image).hexdigest() == IMAGE_HASH
assert (len(image) - 1) // 4096 == (END - 1) // 4096 and len(image) % 4 == 0
assert BASE + len(image) < 0x6C000
assert [image[i : i + 4].hex() for i in HOOKS] == ["ef70a452", "6f50a463", "efc00343"]
cursor = 0
for offset in (*HOOKS, END):
    assert image[cursor:offset] == firmware[cursor:offset]
    cursor = offset + 4
assert not any(
    BASE + END <= addr < BASE + len(image)
    for (addr,) in struct.iter_unpack("<I", firmware)
)


def boot(blob):
    u = Uc(UC_ARCH_RISCV, UC_MODE_RISCV32)
    u.mem_map(0x10000, 0x60000)
    u.mem_map(RAM, 0x8000)
    u.mem_write(BASE, blob)
    u.mem_write(RAM, bytes([0xC9]) * 0x8000)
    u.mem_protect(0x10000, 0x60000, UC_PROT_READ | UC_PROT_EXEC)
    u.emu_start(BASE, BASE + 0x25BE, count=100000)
    assert (
        u.reg_read(PC) == BASE + 0x25BE
        and u.reg_read(GP) == GLOBAL
        and u.reg_read(SP) == RAM + 0x8000
    )
    assert (
        u.mem_read(RAM, 0x2538) == blob[4:0x253C]
        and u.mem_read(RAM + 0x2538, END - 0x5814C) == firmware[0x5814C:]
    )
    return bytes(u.mem_read(RAM, 0x8000))


assert boot(image) == boot(firmware)
print(
    "PASS startup through initialization of stack, global pointer, RAM code, initialized globals and BSS. All RAM identical."
)
print(
    f"PASS three four-byte edits, {TAIL_SIZE} bytes appended, no additional 4 KiB erase blocks."
)
classic = [
    (0, 95, 80),
    (0, 103, 72),
    (0, 110, 57),
    (0, 112, 35),
    (8, 116, 15),
    (42, 116, 0),
    (96, 94, 0),
    (122, 62, 0),
    (127, 25, 0),
    (127, 0, 4),
]


def read_palettes():
    rows = []
    for line in (
        (Path(__file__).resolve().parents[1] / "src/palettes.inc")
        .read_text()
        .splitlines()
    ):
        body = line.partition("#")[0].strip()
        if not body:
            continue
        assert body.startswith(".byte ")
        values = [int(channel) for channel in body[6:].split(",")]
        assert len(values) == 30 and all(0 <= c <= 127 for c in values)
        rows.append(list(struct.iter_unpack("BBB", bytes(values))))
    assert len(rows) == 10 and rows[0] == classic
    assert len(set(map(tuple, rows))) == len(rows)
    return rows


palettes = read_palettes()


def palette_bits(index):
    # Index bits skip the physical Caps Lock indicator.
    return ((index & 14) << 1) | (index & 1)


def code(p):
    assert 0 <= p <= 111
    p += 16
    return ((p & 126) << 1) | (p & 1)


def pair(l, r):
    if l == 10 and r < 10:
        return [253, code(r)]
    return [code(110 if l == 10 else l * 11 + r)]


def expect(l, r, level, single=None, gradient=classic):
    return bytes(
        round(c * min(level, 100) // 100)
        if j == single or (10 - j % 10) <= (l if j < 10 else r)
        else 0
        for j in range(20)
        for c in gradient[9 - j % 10]
    )


def voice(height, level, gradient=classic):
    # Physical indices 84 and 94 are at the top of the two bars.
    strip = bytes(
        c * min(level, 100) // 100 if j < height else 0
        for j, rgb in enumerate(gradient)
        for c in rgb
    )
    return strip * 2


def frame(b, cmd):
    for c in cmd:
        previous = b.events
        assert b.report(c) == 0
        if b.interface is None:
            assert b.events == previous + 1
            assert b.get(-0x371) == c
        else:
            assert b.events == previous
        data = b.frame()
        assert all(84 <= i[0] < 104 for i in b.writes)
        assert data[:252] == keys
    return data[252:]


# Carry a populated decoder through actual driver table changes. A cached
# voice frame must neither render nor reinterpret a stereo byte on the next link.
for interface, cleanup in product((0, 2), (0, 1)):
    board, keys = seeded_board(image, None, cleanup)
    theme_and_mic = [253, code(50), 253, code(35)]
    for cmd in [pair(8, 5), pair(10, 2), theme_and_mic, [253]]:
        frame(board, cmd)
        board.connect_usb(interface)
        assert board.frame()[:252] == keys and 0x1099C in board.routes
        # The Mac sends an ordinary byte when opening either link. Test
        # recovery without it too, except for the shared unfinished prefix.
        start = ([0] if cmd == [253] else []) + [code(35)]
        assert frame(board, start) == expect(3, 2, 60)
        frame(board, cmd)
        board.usb_configure(0)
        assert board.frame()[:252] == keys and 0x1099C in board.routes
        board.reconnect_ble()
        assert board.frame()[:252] == keys and 0x1099C in board.routes
        assert frame(board, start) == expect(3, 2, 60)

    # Distinguish the requested length in SETUP from the actual OUT packet.
    # Even a stock LED byte that resembles a tag cannot replay the last frame.
    board.connect_usb(interface)
    stock, _ = seeded_board(firmware, None, cleanup, interface)
    for requested, received in [(1, 2), (2, 1), (2, 2)]:
        for first in (0x60, 0xA1, 0xC0, 0xE0, 0xFC):
            assert frame(board, theme_and_mic) == voice(5, 60, palettes[9])
            payload = bytes([first]) + bytes(received - 1)
            for b in (board, stock):
                b.usb_report(payload, requested)
                assert b.get(-0x418) == first
            assert board.get(-0x371) == 0
            assert board.frame() == stock.frame() and board.routes == stock.routes
            assert frame(board, [code(35)]) == expect(3, 2, 60)
print("PASS USB interfaces 0 and 2, malformed lengths, deconfiguration and BLE handoff")


# Exercise the same full matrix on BLE and both supported EP0 interfaces.
for interface, cleanup in product((None, 0, 2), (0, 1)):
    wired = interface is not None
    standard, extended, mic = (0xA0, 0xC0, 0xE0) if wired else (0x20, 0x40, 0x80)
    print(
        "USB interface " + str(interface) if wired else "Bluetooth", "cleanup", cleanup
    )
    dut, keys = seeded_board(image, None, cleanup, interface)
    ref, _ = seeded_board(firmware, None, cleanup, interface)
    for b in [dut, ref]:
        for j, r in enumerate((*PC_SAVE[:-2], TP)):
            b.u.reg_write(r, 0x52AA89AF ^ (j * 0x901234))
        b.floor = RAM + 0x8000

        def watch(u, kind, address, size, val, b):
            if RAM + 0x7700 <= address < RAM + 0x8000:
                b.floor = min(b.floor, address)

        b.u.hook_add(UC_HOOK_MEM_WRITE, watch, b)
    for slot, mode, brightness in [
        (1, 2, 26),
        (2, 1, 60),
        (3, 4, 100),
        (1, 5, 0),
        (1, 3, 125),
        (1, 0, 30),
    ]:
        for b in (ref, dut):
            b.put(-0x7C0, 4 if wired else slot)
            b.put(0x529, mode)
            b.put(0x52A, brightness)
        for l in range(11):
            for r in range(11):
                cmd = pair(l, r)
                assert all(c > 31 and not c & 2 for c in cmd)
                d = frame(dut, cmd)
                assert d == expect(l, r, brightness), (slot, mode, l, r, cmd, d)
                assert [x[0] for x in dut.writes[-20:]] == list(range(84, 104)), (
                    l,
                    r,
                    mode,
                    dut.writes,
                )
        for pixel in range(20):
            assert frame(dut, [253, code(pixel + 10)]) == expect(
                0, 0, brightness, pixel
            )
        # Enter from the ordinary state at any height. Exercise every transition
        # with just one packet, including level 0, which stays in voice mode.
        for h in range(11):
            start = code(30 + h)
            assert start & 2 == 0 and 0x5C <= start <= 0x70
            assert frame(dut, [code(0), start]) == expect(
                *divmod(30 + h, 11), brightness
            )
            assert frame(dut, [253, start]) == voice(h, brightness)
            assert dut.get(-0x418) == mic
            for next_h in range(11):
                assert frame(dut, [code(30 + next_h)]) == voice(next_h, brightness)
                assert dut.get(-0x418) == mic
                assert [x[0] for x in dut.writes[-20:]] == list(range(84, 104))
                assert frame(dut, [start]) == voice(h, brightness)
            assert frame(dut, [code(0)]) == bytes(60) and dut.get(-0x418) == standard
            assert frame(dut, [start]) == expect(*divmod(30 + h, 11), brightness)
            # Back-to-back prefix writes, including recovery from a dropped payload.
            for v in (253, 253, start):
                assert dut.report(v) == 0
            pixels = dut.frame()
            assert pixels == keys + voice(h, brightness) and dut.get(-0x418) == mic
            assert frame(dut, [253, code(10 + h)]) == expect(0, 0, brightness, h)
        assert dut.report(0) == 0
        assert dut.get(-0x418) == 0
        dut.frame()
    print(
        "PASS top-down voice, 11 start heights and 121 direct transitions in each of six modes"
    )
    print(
        "PASS all 121 stereo combinations and 20 single LED positions across six modes"
    )
    # Verify the exact colors from the source table, including the extended
    # stereo prefix, the one-report microphone fast path and height zero.
    for index, palette in enumerate(palettes):
        theme = [253, code(41 + index)]
        bits = palette_bits(index)
        frame(dut, theme)
        assert dut.get(-0x418) == extended | bits
        for brightness in (100, 26):
            dut.put(0x52A, brightness)
            for l in range(11):
                for r in range(11):
                    reports = pair(l, r)
                    actual = frame(dut, reports)
                    assert actual == expect(l, r, brightness, gradient=palette)
                    assert (
                        dut.get(-0x418)
                        == (extended if len(reports) > 1 else standard) | bits
                    )
            for pixel in range(20):
                assert frame(dut, [253, code(10 + pixel)]) == expect(
                    0, 0, brightness, pixel, palette
                )
            for h in range(11):
                assert frame(dut, [253, code(30 + h)]) == voice(h, brightness, palette)
                for next_h in range(11):
                    assert frame(dut, [code(30 + next_h)]) == voice(
                        next_h, brightness, palette
                    )
                    assert dut.get(-0x418) == mic | bits
                    assert frame(dut, [code(30 + h)]) == voice(h, brightness, palette)
            assert frame(dut, [code(0)]) == bytes(60)
            assert frame(dut, [code(40)]) == expect(3, 7, brightness, gradient=palette)
            # Repeated prefix when the prior payload was lost.
            assert frame(dut, [253, 253, code(38)]) == voice(8, brightness, palette)
        # Every palette can replace any other one, including from voice mode.
        for other, colors in enumerate(palettes):
            frame(dut, theme + [253, code(35)])
            assert frame(dut, [253, code(41 + other), code(110)]) == expect(
                10, 10, brightness, gradient=colors
            )
        for reset in (0, 2, 0x11, 0x1D, 0xFF):
            frame(dut, theme + [reset])
            assert dut.get(-0x418) == reset
            assert frame(dut, [code(110)]) == expect(10, 10, brightness)
            assert dut.get(-0x418) == standard
    print(
        "PASS all 10 palettes, stereo heights, pixels, mic transitions, theme changes and resets"
    )
    # Invalid state must never index beyond the ten RGB rows.
    for invalid in range(10, 16):
        for mode in (standard, extended, 0x60, mic):
            frame(dut, [code(110)])
            dut.put(-0x418, mode | palette_bits(invalid))
            dut.frame()
            assert 0x1099C in dut.routes
            assert frame(dut, [code(110)]) == expect(10, 10, brightness)
            assert dut.get(-0x418) == standard
    print("PASS invalid palette fallback and recovery in all decoder states")
    ref, keys = seeded_board(firmware, None, cleanup, interface)
    dut2, _ = seeded_board(image, None, cleanup, interface)
    for c in range(256):
        a = frame(ref, [c])
        b = frame(dut2, [c])
        if (c < 32 and (wired or c not in COLORS)) or c & 2:
            assert a == b and dut2.get(-0x418) == c, c
        if c >= 32 and not c & 2 and c != 253:
            assert dut2.get(-0x418) == standard
    print("PASS untagged commands and Caps Lock unchanged, all 256 byte values checked")
    # Exercise all input bytes after stereo, prefix, extended and voice states.
    # Prefix, per-pixel and stereo requests must continue to work after voice.
    for state, setup in [
        (standard, [code(0), code(0)]),
        (0x60, [253]),
        (extended, [253, code(2)]),
        (mic, [253, code(35)]),
    ]:
        for c in range(256):
            for v in [0] + setup:
                assert dut2.report(v) == 0
            assert dut2.get(-0x418) == state
            result = frame(dut2, [c])
            if c < 32 or c & 2:
                expected = c
                if not wired and c in COLORS:
                    _, lc, rc = COLORS[c]
                    assert (
                        result
                        == bytes(x * 60 // 100 for x in lc) * 10
                        + bytes(x * 60 // 100 for x in rc) * 10
                    )
                else:
                    assert result == frame(ref, [c])
            elif c == 253:
                expected = 0x60
            else:
                n = ((c >> 1) & 126) + (c & 1) - 16
                assert code(n) == c
                if state in (0x60, mic) and 30 <= n <= 40:
                    expected = mic
                    assert result == voice(n - 30, 60)
                elif state == 0x60:
                    expected = extended
                    if n < 10:
                        assert result == expect(10, n, 60)
                    elif n < 30:
                        assert result == expect(0, 0, 60, n - 10)
                    else:
                        if 41 <= n <= 50:
                            expected |= palette_bits(n - 41)
                        assert result == frame(ref, [c])
                else:
                    expected = standard
                    assert result == expect(*divmod(120 if n == 110 else n, 11), 60)
            assert dut2.get(-0x418) == expected, (state, c, expected, dut2.get(-0x418))
    print(
        "PASS all 256 input bytes from each decoder state, including Caps and preset exits"
    )
    for value in [BASE + 0x56D14, BASE + 0x56968, 0]:
        for x in [ref, dut2]:
            x.put(-0x658, word(value))
        for c in [
            0,
            0x1D,
            0x20,
            0x80,
            0xFD,
            0xA1,
            0xFD,
            code(50),
            code(110),
            0xFD,
            code(30),
            code(35),
            code(40),
            0,
        ]:
            assert frame(ref, [c]) == frame(dut2, [c])
    print(
        "PASS inactive transport fallback, renderer fixture peak stack depth",
        RAM + 0x8000 - dut.floor,
    )
    assert RAM + 0x8000 - dut.floor <= 116
    # Compare stock behavior with a voice code resident while an indicator takes priority.
    # Under cleanup=0, clearing driver power triggers hardware writes outside this fixture.
    guards = [
        (-0x7C1, 0),
        (-0x594, 1),
        (-0x593, 1),
        (-0x590, 1),
        (-0x53C, 1),
        (0x528, 0),
        (-0x418, 0),
    ]
    if wired:
        guards.extend([(-0x7C0, 1), (-0x443, 0)])
    else:
        guards.extend([(-0x3FE, 0), (-0x3EF, 1)])
    if cleanup:
        guards.append((-0x7D8, 0))
    for addr, v in guards:
        ref, keys = seeded_board(firmware, None, cleanup, interface)
        test, _ = seeded_board(image, None, cleanup, interface)
        for board in (test, ref):
            assert board.report(253) == board.report(code(50)) == 0
            assert board.report(253) == board.report(code(5 + 30)) == 0
            if addr == -0x590:
                board.put(-0x58C, word(board.time))
            board.put(addr, v)
        view = test.frame()
        assert view == ref.frame() and view[:252] == keys and test.routes == ref.routes
    print("PASS stock priority with voice active,", len(guards), "state checks")
print("PASS exact wired and Bluetooth meter image", IMAGE_HASH)
destination = Path("voice.bin")
if not destination.exists() or destination.read_bytes() != image:
    destination.write_bytes(image)
