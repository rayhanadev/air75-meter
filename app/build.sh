#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
default="$PWD/Air75 Meter.app"
out="${1:-$default}"
[[ "$out" == /*.app ]] || { echo "Please provide an absolute path ending in .app" >&2; exit 2; }
if [[ -e "$out" && "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$out/Contents/Info.plist" 2>/dev/null)" != io.github.rayhanadev.Air75Meter ]]; then
  echo "An unrelated bundle already exists at $out" >&2; exit 2
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
target=arm64-apple-macosx14.2
export MACOSX_DEPLOYMENT_TARGET=14.2
usb=../firmware/usb
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=~"
export CFLAGS="${CFLAGS:-} -ffile-prefix-map=$HOME=~"
cargo build --locked --release --manifest-path "$usb/Cargo.toml" --lib --target-dir "$tmp/usb"

for src in AudioTap AudioLevels; do
  xcrun clang -target "$target" -fobjc-arc -O2 -c "Sources/$src.m" -o "$tmp/$src.o"
done
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$target" \
    -import-objc-header Sources/Bridge.h Sources/*.swift "$tmp"/*.o "$tmp/usb/release/libair75_usb.a" \
    -framework Foundation -framework AppKit -framework SwiftUI -framework CoreAudio \
    -liconv -framework CoreFoundation -framework IOKit -framework CoreGraphics -framework ServiceManagement -framework AudioToolbox -framework AVFoundation -o "$tmp/Air75Meter"
mkdir "$tmp/Meter.iconset"
xcrun swift - "$tmp/Meter.iconset" <<'ICON'
import AppKit
let root = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let n = points * density
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(n)/1024, y: CGFloat(n)/1024)
        let tile = NSBezierPath(roundedRect: CGRect(x: 96, y: 96, width: 832, height: 832), xRadius: 187, yRadius: 187)
        NSGradient(starting: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.105, alpha: 1),
                   ending: NSColor(srgbRed: 0.19, green: 0.21, blue: 0.25, alpha: 1))!.draw(in: tile, angle: 90)
        let colors = [0x27e8b7, 0x42e588, 0x89ea61, 0xffca45, 0xff694f]
        for column in 0..<2 {
            for row in 0..<5 {
                let c = colors[row]
                NSColor(srgbRed: CGFloat(c >> 16)/255, green: CGFloat(c >> 8 & 255)/255,
                        blue: CGFloat(c & 255)/255, alpha: column == 1 && row >= 3 ? 0.14 : 1).setFill()
                let rect = CGRect(x: 270 + 269*column, y: 236 + 115*row, width: 215, height: 90)
                NSBezierPath(roundedRect: rect, xRadius: 20, yRadius: 20).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = density == 1 ? "" : "@2x"
        let url = root.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}
ICON
iconutil -c icns "$tmp/Meter.iconset" -o "$tmp/Meter.icns"
stage="$tmp/Air75 Meter.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
python3 - ../firmware/src/palettes.inc "$stage/Contents/Resources/Palettes.rgb" <<'PALETTES'
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
values = [[int(n) for n in row.split("#")[0].strip().removeprefix(".byte ").split(",")] for row in lines]
if len(values) != 10 or any(len(row) != 30 or min(row) < 0 or max(row) > 127 for row in values):
    raise SystemExit("Invalid meter colors")
pathlib.Path(sys.argv[2]).write_bytes(bytes(v for row in values for v in row))
PALETTES
cp -X Resources/Info.plist "$stage/Contents/"
cp -X ../LICENSE Resources/*.txt "$usb/NOTICE.txt" "$tmp/Meter.icns" "$stage/Contents/Resources/"
mv "$tmp/Air75Meter" "$stage/Contents/MacOS/Air75Meter"
codesign --force --timestamp=none --sign "${AIR75_SIGN_IDENTITY:--}" "$stage"
codesign --verify --strict "$stage"
mkdir -p "$(dirname "$out")"
ditto --noextattr "$stage" "$out"
# iCloud Drive adds FinderInfo to synced bundles. Strict validation runs in staging.
codesign --verify "$out"
printf 'Built %s\n' "$out"
