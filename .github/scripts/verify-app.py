#!/usr/bin/env python3
"""Check the actual bundle before signing off on an archive or download."""

from pathlib import Path
import plistlib
import subprocess
import sys

from version import PROJECT, read_versions


def verify_app(app):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    version, build = read_versions(PROJECT.read_text())
    expected = {
        "CFBundleIdentifier": "com.acehinnnqru.Shooot",
        "CFBundleExecutable": "Shooot",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": str(build),
        "CFBundleIconFile": "AppIcon",
    }
    for key, value in expected.items():
        if info.get(key) != value:
            sys.exit(f"Unexpected {key} in {app.name}, expected {value}.")
    if not (contents / "Resources/AppIcon.icns").is_file():
        sys.exit("Missing compiled app icon.")
    archs = subprocess.check_output(["lipo", "-archs", contents / "MacOS/Shooot"], text=True)
    if not {"arm64", "x86_64"}.issubset(archs.split()):
        sys.exit(f"Expected a universal Shooot binary, found {archs.strip()}.")


if __name__ == "__main__":
    verify_app(Path(sys.argv[1]))
