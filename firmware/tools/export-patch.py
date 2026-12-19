# /// script
# requires-python = ">=3.11"
# dependencies = ["unicorn==2.1.4"]
# ///
"""Verify the app's embedded patch against sidelights.S. Pass --write to regenerate."""

import argparse
import base64
from pathlib import Path
import textwrap

from check import END, HOOK, assemble


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="update FirmwareImage.swift")
    args = parser.parse_args()

    # assemble() verifies the overlay hash and asserts that the gap bytes are zero.
    raw = assemble()
    if len(raw) != END + 1056:
        raise SystemExit("Unexpected overlay size")
    patch = raw[HOOK : HOOK + 4] + raw[0x138EC:0x138F0] + raw[END:]
    encoded = base64.b64encode(patch).decode("ascii")
    lines = "".join(f"    {line}\n" for line in textwrap.wrap(encoded, 80))

    path = Path(__file__).resolve().parents[2] / "app/Sources/FirmwareImage.swift"
    original = path.read_text()
    opening = '    private static let overlay = """\n'
    start = original.index(opening) + len(opening)
    end = original.index('    """', start)
    expected = original[:start] + lines + original[end:]
    if args.write:
        path.write_text(expected)
    elif expected != original:
        raise SystemExit("Embedded patch differs from sidelights.S. Run export-patch.py --write and recheck the image hash.")
    print("PASS two hooks and 1056-byte tail match the verified assembly")


if __name__ == "__main__":
    main()
