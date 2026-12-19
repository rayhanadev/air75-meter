"""Stage the CLI-built arm64 app for Xcode's Developer ID export."""

import datetime
import pathlib
import plistlib
import re
import subprocess
import sys


def write_plist(path, contents):
    with path.open("xb") as output:
        plistlib.dump(contents, output)


def main(app, directory, team):
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise ValueError("Expected a ten-character Apple team ID")
    archive = directory / "Air75Meter.xcarchive"
    archive.mkdir()
    relative = pathlib.Path("Applications") / app.name
    staged = archive / "Products" / relative
    staged.parent.mkdir(parents=True)
    subprocess.run(["ditto", "--noextattr", app, staged], check=True)
    # Give Xcode the same runtime flags and entitlements to preserve at export.
    subprocess.run([
        "codesign", "--force", "--sign", "-", "--timestamp=none", "--options", "runtime",
        "--entitlements", pathlib.Path(__file__).with_name("release.entitlements"), staged
    ], check=True)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", staged], check=True)
    plist = plistlib.loads((staged / "Contents/Info.plist").read_bytes())
    binary = staged / "Contents/MacOS" / plist["CFBundleExecutable"]
    archs = subprocess.check_output(["xcrun", "lipo", "-archs", binary], text=True).split()
    if archs != ["arm64"]:
        raise ValueError(f"Expected Apple silicon build, got {archs}")
    props = {key: plist[key] for key in (
        "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"
    )}
    props.update(ApplicationPath=str(relative), Architectures=archs, SigningIdentity="", Team="")
    write_plist(archive / "Info.plist", {
        "ArchiveVersion": 2,
        "ApplicationProperties": props,
        "CreationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
        "Name": plist["CFBundleName"],
        "SchemeName": plist["CFBundleExecutable"],
    })
    write_plist(directory / "ExportOptions.plist", {
        "method": "developer-id",
        "destination": "export",
        "teamID": team,
        "signingStyle": "automatic",
    })


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3])
