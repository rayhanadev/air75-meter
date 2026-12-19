# /// script
# requires-python = ">=3.11"
# dependencies = ["unicorn==2.1.4"]
# ///
"""Offline execution of the Air75 V3 USB, BLE and LED routines. No device I/O."""

import hashlib
import struct
import sys
from pathlib import Path
from zipfile import ZipFile

from unicorn import (
    UC_ARCH_RISCV,
    UC_HOOK_CODE,
    UC_MODE_RISCV32,
    UC_PROT_EXEC,
    UC_PROT_READ,
    Uc,
    UcError,
)
from unicorn.riscv_const import UC_RISCV_REG_A0 as A0
from unicorn.riscv_const import UC_RISCV_REG_GP as GP
from unicorn.riscv_const import UC_RISCV_REG_PC as PC
from unicorn.riscv_const import UC_RISCV_REG_RA as RA
from unicorn.riscv_const import UC_RISCV_REG_S0 as S0
from unicorn.riscv_const import UC_RISCV_REG_S2 as S2
from unicorn.riscv_const import UC_RISCV_REG_SP as SP

BASE = 0x13000
RAM = 0x20000000
GLOBAL = RAM + 0x3630
STOP = 0x7F000
ORIGINAL = "a5a0450dc2a6cf2d5e4906264f4c0fce00c5d1e053d763e1822c485d1ab256f0"
DESC = "1f9f292b262fa0afbe1c941f6039e85e0e5beeb4c6aebf141a52c2ca129a5114"
USB_DESC = "f9655a3edfbbd6456802a9643cd138ee859aa1f1ae03bc21c522edfac1343ae2"
USB_CONSUMER_DESC = "a98f77e877f23f8f629525688782e034c9b56cca7f4606354abdd8f0605b3baa"
HOOK = 0x116D2
BLE_HOOK = 0x138EC
USB_HOOK = 0x1CAB8
HOOKS = (HOOK, BLE_HOOK, USB_HOOK)
END = 0x58B1C
BLE = BASE + 0x56478
USB = RAM + 0x5930
EP0 = RAM + 0x56F0
PC_SAVE = (S0, S0 + 1, *range(S2, S2 + 10), SP, GP)


def check(test, message):
    if not test:
        raise AssertionError(message)


def read_file(path):
    if path.suffix.lower() == ".zip":
        with ZipFile(path) as archive:
            entry = archive.getinfo("Air75V3_ANSI_v2.0.2.8_20261130.bin")
            check(entry.file_size == END, "Incorrect firmware size")
            data = archive.read(entry)
    else:
        data = path.read_bytes()
    check(
        len(data) == END and hashlib.sha256(data).hexdigest() == ORIGINAL,
        "Wrong firmware. Requires the official Air75 V3 ANSI 2.0.2.8 image.",
    )
    check(
        hashlib.sha256(data[0x5727C : 0x5727C + 249]).hexdigest() == DESC,
        "BLE HID descriptor differs",
    )
    check(
        hashlib.sha256(data[0x56BA8 : 0x56BA8 + 62]).hexdigest() == USB_DESC,
        "USB keyboard descriptor differs",
    )
    check(
        hashlib.sha256(data[0x56B2C : 0x56B2C + 123]).hexdigest() == USB_CONSUMER_DESC,
        "USB mouse and consumer descriptor differs",
    )
    check(data[HOOK : HOOK + 4] == bytes.fromhex("eff0afac"), "Renderer differs")
    check(data[BLE_HOOK : BLE_HOOK + 4].hex() == "6f90302f", "BLE callback differs")
    check(data[USB_HOOK : USB_HOOK + 4].hex() == "ef007012", "USB callback differs")
    check(data[0x58AD4:0x58AD6] == bytes([6, 2]), "Not output report 6")
    return data


def word(n):
    return struct.pack("<I", n)


class TestBoard:
    def __init__(self, image, overlay=None, cleanup=1, interface=None):
        u = self.u = Uc(UC_ARCH_RISCV, UC_MODE_RISCV32)
        u.mem_map(0x10000, 0x70000)
        u.mem_map(RAM, 0x8000)
        u.mem_map(
            0x40001000, 0x1000, UC_PROT_READ
        )  # simulated idle peripheral registers
        u.mem_write(BASE, image)
        # Recreate stock startup's executable RAM and initialized globals.
        u.mem_write(RAM, image[4:0x253C])
        u.mem_write(RAM + 0x2538, image[0x5814C:END])
        if overlay is not None:
            for offset in HOOKS:
                u.mem_write(BASE + offset, overlay[offset : offset + 4])
            u.mem_write(BASE + END, overlay[END:])
        u.mem_protect(0x10000, 0x70000, UC_PROT_READ | UC_PROT_EXEC)
        u.reg_write(GP, GLOBAL)
        u.reg_write(SP, RAM + 0x8000)
        self.time = 5500
        self.routes = []
        self.events = 0
        self.usb_calls = 0
        self.writes = []

        def stub(u, addr, size, unused):
            if addr == RAM + 0x2216:
                u.reg_write(A0, self.time)
            elif addr == BASE + 0x33BF0:
                self.events += 1
                u.reg_write(A0, 0)
            elif addr == BASE + 0x3AD8E:
                # Allocate simulated GATT handles in the actual stock HID table.
                self.attrs = u.reg_read(A0)
                self.write_handler = self.read32(u.reg_read(A0 + 3) + 4) - BASE
                check(self.write_handler == 0x22134, "Unexpected HID callback")
                for n in range(u.reg_read(A0 + 1)):
                    u.mem_write(self.attrs + 16 * n + 10, struct.pack("<H", n + 1))
                u.reg_write(A0, 0)
            else:
                u.reg_write(A0, 0)
            u.reg_write(PC, u.reg_read(RA))

        def trace(u, addr, size, unused):
            if addr == BASE + 0x04A2A:
                self.writes.append(tuple(u.reg_read(A0 + i) for i in range(4)))
            elif addr == BASE + USB_HOOK:
                self.usb_calls += 1
            else:
                self.routes.append(addr - BASE)

        for addr in (RAM + 0x2216, BASE + 0x33BF0, BASE + 0x3AE3C, BASE + 0x3AD8E):
            u.hook_add(UC_HOOK_CODE, stub, begin=addr, end=addr)
        for off in (HOOK, USB_HOOK, 0x1099C, 0x116D6, 0x04A2A):
            u.hook_add(UC_HOOK_CODE, trace, begin=BASE + off, end=BASE + off)
        self.call(0x2247E)
        self.call(0x21CC4, GLOBAL - 0x7D4, RAM + 0x26FC)
        self.call(0x22754, BASE + BLE_HOOK)
        table = self.read32(GLOBAL - 0x37C)
        records = [
            struct.unpack("<HHBBBx", u.mem_read(table + 8 * i, 8))
            for i in range(self.get(-0x394))
        ]
        handles = [
            h for h, _, rid, kind, mode in records if (rid, kind, mode) == (6, 2, 1)
        ]
        check(len(handles) == 1, "Expected a single output characteristic for report 6")
        self.output_attr = self.attrs + (handles[0] - 1) * 16
        check(
            self.read32(self.output_attr + 12) == GLOBAL - 0x371,
            "Unexpected output storage",
        )
        # Fixture is an awake, settled BLE keyboard in rhythm mode, no keys down.
        for offset, data in [
            (-0x3B7, 1),
            (-0x3B0, 1),
            (-0x39E, bytes([9, 0])),
            (-0x789, 1),
            (-0x658, word(BLE)),
            (-0x3FE, 1),
            (-0x3EF, 0),
            (-0x7C0, 1),
            (-0x410, 0),
            (-0x7D8, 1),
            (-0x540, 1),
            (-0x4EA, struct.pack("<H", 3000)),
            (-0x576, cleanup),
            (-0x57E, 1),
            (-0x7C1, 255),
            (0x528, 1),
            (0x529, 4),
            (0x52A, 60),
            (0x52B, 2),
        ]:
            self.put(offset, data)
        self.interface = None
        if interface is not None:
            self.connect_usb(interface)
        for i in range(24):
            self.frame()

    def connect_usb(self, interface):
        # Model the wired switch and install the stock USB driver table.
        if not self.read32(GLOBAL - 0x64C):
            self.u.mem_map(0x40008000, 0x1000)  # USB controller
            self.u.mem_map(0xE000E000, 0x1000)  # interrupt controller
            self.put(-0x64C, word(EP0))
        self.interface = interface
        self.u.mem_write(0x400010A4, word(0x30))  # Cable connected, switch wired
        self.put(-0x7C0, 4)
        self.put(-0x3FE, 0)
        self.call(0x1D47E, BASE + 0x56968)
        self.call(0x1D512)
        check(self.read32(GLOBAL - 0x658) == USB, "Unexpected USB driver")
        self.usb_configure(1)

    def usb_configure(self, value):
        self.usb_packet(0xB0, struct.pack("<BBHHH", 0, 9, value, 0, 0))
        check(self.get(-0x443) == value, "SET_CONFIGURATION failed")

    def reconnect_ble(self):
        self.interface = None
        self.u.mem_write(0x400010A4, word(0))
        self.put(-0x7C0, 1)
        self.put(-0x3FE, 1)
        self.call(0x0F184, BLE)
        check(self.read32(GLOBAL - 0x658) == BLE, "Unexpected BLE driver")

    def usb_packet(self, status, data):
        # Execute the actual USB interrupt handler from its entry point.
        self.u.mem_write(0x40008006, bytes([2, status, len(data)]))
        self.u.mem_write(EP0, data)
        self.call(0x1C88E)

    def usb_report(self, data, length):
        # HID SET_REPORT(Output, ID 0), then the endpoint-zero OUT transfer.
        setup = struct.pack("<BBHHH", 0x21, 9, 0x0200, self.interface, length)
        self.usb_packet(0xB0, setup)
        check(
            self.get(-0x43B) == 9 and self.u.mem_read(0x40008022, 1)[0] == 0xC0,
            "SET_REPORT rejected",
        )
        previous = self.usb_calls
        self.usb_packet(0x40, data)
        check(self.usb_calls == previous + 1, "SET_REPORT did not dispatch once")

    def read32(self, address):
        return int.from_bytes(self.u.mem_read(address, 4), "little")

    def put(self, offset, data):
        self.u.mem_write(
            GLOBAL + offset, bytes([data]) if isinstance(data, int) else data
        )

    def get(self, offset):
        return self.u.mem_read(GLOBAL + offset, 1)[0]

    def call(self, offset, *args):
        u = self.u
        u.reg_write(RA, STOP)
        for i, v in enumerate(args):
            u.reg_write(A0 + i, v)
        before = [u.reg_read(r) for r in PC_SAVE]
        try:
            u.emu_start(BASE + offset, STOP, count=100000)
        except UcError as exc:
            raise RuntimeError(
                f"{exc} at {u.reg_read(PC):#x} (offset {u.reg_read(PC) - BASE:#x})"
            ) from exc
        check(u.reg_read(PC) == STOP, "Instruction limit exceeded")
        check(before == [u.reg_read(r) for r in PC_SAVE], "Callee-saved state changed")
        return u.reg_read(A0)

    def report(self, payload, n=1):
        if self.interface is not None:
            self.usb_report(bytes([payload]), n)
            return 0
        body = RAM + 0x7510
        self.u.mem_write(body, bytes([payload]))
        return self.call(self.write_handler, 9, self.output_attr, body, n, 0, 0)

    def frame(self):
        self.time += 200
        self.writes = []
        self.routes = []
        self.call(0x11522)
        self.call(0x04AD2, RAM + 0x7100, 0, 312)
        return bytes(self.u.mem_read(RAM + 0x7100, 312))


TAIL_SIZE = 1216
IMAGE_HASH = "4ed004a0f2468bf064327294ac96409dae6a2105e6184f31e1961d7a93c5942d"
PROGRAM = "961287acdc964e199e20f19174b5e64c0025e643427e79dfaa5e0afbe53c3307"
COLORS = {
    0x11: ("red", (64, 0, 0), (64, 0, 0)),
    0x14: ("green", (0, 64, 0), (0, 64, 0)),
    0x15: ("blue", (0, 0, 64), (0, 0, 64)),
    0x18: ("off", (0, 0, 0), (0, 0, 0)),
    0x19: ("left amber", (64, 24, 0), (0, 0, 0)),
    0x1C: ("right cyan", (0, 0, 0), (0, 48, 64)),
    0x1D: ("red and blue", (64, 0, 0), (0, 0, 64)),
}


def assemble():
    import shutil
    import subprocess
    import tempfile

    def llvm(name):
        path = shutil.which(name)
        if path:
            return path
        for root in ("/opt/homebrew/opt/llvm/bin", "/usr/local/opt/llvm/bin"):
            local = Path(root) / name
            if local.is_file():
                return str(local)
        raise SystemExit(
            f"Missing {name}. Install LLVM and add its bin directory to PATH."
        )

    with tempfile.TemporaryDirectory() as tmp:
        obj = Path(tmp) / "test.o"
        raw = Path(tmp) / "test.raw"
        subprocess.run(
            [
                llvm("llvm-mc"),
                "-triple=riscv32",
                "-mattr=+m,+c,-relax",
                "-filetype=obj",
                "-I",
                Path(__file__).resolve().parents[1] / "src",
                Path(__file__).resolve().parents[1] / "src/sidelights.S",
                "-o",
                obj,
            ],
            check=True,
        )
        subprocess.run(
            [llvm("llvm-objcopy"), "--only-section=.text", "-O", "binary", obj, raw],
            check=True,
        )
        overlay = raw.read_bytes()
    check(
        hashlib.sha256(overlay).hexdigest() == PROGRAM,
        "The assembly differs from the tested overlay. Review it before updating the test digest.",
    )
    check(len(overlay) == END + TAIL_SIZE, "Unexpected overlay size")
    cursor = 0
    for offset in (*HOOKS, END):
        check(
            not any(overlay[cursor:offset]), "Unexpected change outside the three hooks"
        )
        cursor = offset + 4
    return overlay


def seeded_board(image, overlay, cleanup, interface=None):
    board = TestBoard(image, overlay, cleanup, interface)
    expected = b""
    for i in range(84):
        rgb = (i + 1, (i * 7 + 2) % 127, (i * 13 + 3) % 127)
        expected += bytes(rgb)
        board.call(0x04A2A, i, *rgb)
    check(board.frame()[:252] == expected, "Could not seed key LEDs")
    return board, expected


def exercise(image, overlay):
    print("Air75 V3 ANSI 2.0.2.8   |   offline RV32IMC test")
    print("Official image verified. Bluetooth and USB keyboard report maps match.")
    print(
        f"Emulated change includes three 4-byte hooks and {len(overlay) - END} bytes in virtual memory."
    )
    print("Output report 6  |  preset        |  left RGB        |  right RGB")
    ordinary = tagged = brightness = guards = modes = 0
    for option in (1, 0):
        stock, keys = seeded_board(image, None, option)
        proto, _ = seeded_board(image, overlay, option)

        def deliver(b, payload, keys=keys):
            events = b.events
            check(b.report(payload) == 0, "Output handler did not complete")
            check(b.events == events + 1, "Expected HID event")
            check(
                b.get(-0x371) == b.get(-0x418) == payload,
                "BLE output failed to reach application state",
            )
            frame = b.frame()
            check(frame[:252] == keys, "A key RGB value changed")
            check(
                all(84 <= w[0] < 104 for w in b.writes), "Side renderer addressed a key"
            )
            return frame

        for payload in range(32):
            original = deliver(stock, payload)
            frame = deliver(proto, payload)
            if payload not in COLORS:
                check(
                    original == frame
                    and proto.routes == stock.routes
                    and proto.writes == stock.writes,
                    f"Ordinary report mismatch {payload:#x}",
                )
                ordinary += 1
                continue
            label, left, right = COLORS[payload]
            check(
                proto.routes == [HOOK, 0x116D6],
                f"Expected custom path for {payload:#x}",
            )
            check(stock.routes == [HOOK, 0x1099C, 0x116D6], "Unexpected stock path")
            check(
                frame[252:]
                == bytes(v * 60 // 100 for v in left) * 10
                + bytes(v * 60 // 100 for v in right) * 10,
                "Unexpected pixels at 60 percent",
            )
            if option == 1:
                print(
                    f"06 {payload:02X}            |  {label:<13} |  {tuple(frame[252:255])!s:<15} |  {tuple(frame[-3:])}"
                )
            tagged += 1

        # The app releases the indicator by restoring its original ordinary byte.
        for level in (0, 1, 25, 60, 100):
            proto.put(0x52A, level)
            stock.put(0x52A, level)
            for payload, (_, left, right) in COLORS.items():
                deliver(stock, payload)
                frame = deliver(proto, payload)
                expected = (
                    bytes(v * level // 100 for v in left) * 10
                    + bytes(v * level // 100 for v in right) * 10
                )
                check(frame[252:] == expected, "Brightness or per-bar pixel mismatch")
                check(
                    deliver(proto, 0) == deliver(stock, 0),
                    "Failed to return to stock lighting",
                )
                brightness += 1
        # Simulate driver state changes while the cached report is still present.
        for address, value in [
            (-0x658, word(BASE + 0x56D14)),
            (-0x658, word(BASE + 0x56968)),
            (-0x3FE, b"\x00"),
            (-0x3EF, b"\x01"),
            (0x528, b"\x00"),
            (-0x418, b"\x00"),
        ]:
            for b in (stock, proto):
                deliver(b, 0x1D)
                b.put(address, value)
            candidate = proto.frame()
            original = stock.frame()
            check(
                proto.routes == stock.routes and candidate == original,
                f"Stock fallback failed at {address:#x}",
            )
            for b in (stock, proto):
                b.put(
                    address,
                    word(BLE) if address == -0x658 else int(address in (-0x3FE, 0x528)),
                )
                deliver(b, 0)
            guards += 1
        # Exercise all six dispatch entries present in this image.
        for mode in range(6):
            for b in (stock, proto):
                b.put(0x529, mode)
                b.put(0x52A, 60)
            for payload, (_, left, right) in COLORS.items():
                deliver(stock, payload)
                frame = deliver(proto, payload)
                expect = (
                    bytes(v * 60 // 100 for v in left) * 10
                    + bytes(v * 60 // 100 for v in right) * 10
                )
                check(
                    frame[252:] == expect,
                    f"Mode {mode} did not yield the requested colors",
                )
                check(
                    deliver(proto, 0) == deliver(stock, 0),
                    f"Mode {mode} did not resume stock lighting",
                )
                modes += 1
    print(
        f"PASS   {modes} preset and release cases across six stock renderer paths and two status settings"
    )
    print(
        f"PASS   {tagged} preset cases and {ordinary} other cases across all 32 five-bit values and two status settings"
    )
    print(
        f"PASS   {brightness} brightness and release cases, plus {guards} transport or state fallback cases"
    )
    for interface in (0, 2):
        wired, keys = seeded_board(image, overlay, 1, interface)
        reference, _ = seeded_board(image, None, 1, interface)
        for payload in range(32):
            wired.report(payload)
            reference.report(payload)
            check(
                wired.frame() == reference.frame()
                and wired.routes == reference.routes
                and wired.get(-0x418) == payload,
                f"USB interface {interface} changed indicator byte {payload:#x}",
            )
        # The full stereo command should illuminate both bars identically.
        wired.report(0xFC)
        frame = wired.frame()
        check(
            frame[:252] == keys
            and frame[252:282] == frame[282:]
            and all(any(frame[i : i + 3]) for i in range(252, 312, 3))
            and wired.routes == [HOOK, 0x116D6],
            f"USB interface {interface} did not render both full bars",
        )
        wired.report(0)
        reference.report(0)
        check(wired.frame() == reference.frame(), "USB release failed")
    print("PASS   USB SET_REPORT, indicators and release on interfaces 0 and 2")
    print("PASS   All 84 seeded key colors stayed intact.")
    print(
        "The simulator stops at the firmware RGB buffer. Physical LEDs remain untested."
    )


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: uv run check.py path/to/NuPhy-2.0.2.8.zip")
    exercise(read_file(Path(sys.argv[1])), assemble())
