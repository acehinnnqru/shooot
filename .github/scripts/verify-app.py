#!/usr/bin/env python3
"""Verify the actual release bundle, including the boundary between channels."""

import argparse
from pathlib import Path
import plistlib
import subprocess
import sys

from updates import BUNDLE_ID, MACH_LOOKUP, settings
from version import PROJECT, read_versions


def verify_app(app, direct_key, signed, profile):
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    version, build = read_versions(PROJECT.read_text())
    expected = {
        "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleExecutable": "Shooot",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": str(build),
        "CFBundleIconFile": "AppIcon",
    }
    binary = contents / "MacOS/Shooot"
    archs = subprocess.check_output(["lipo", "-archs", binary], text=True).split()
    if not {"arm64", "x86_64"}.issubset(archs):
        sys.exit("Expected a universal Shooot binary.")
    linked = subprocess.check_output(["otool", "-L", binary], text=True)
    framework = contents / "Frameworks/Sparkle.framework"
    if direct_key is not None:
        expected.update(settings(direct_key))
        if linked.count("@rpath/Sparkle.framework/") != len(archs) or not (framework / "Sparkle").is_file():
            sys.exit("Missing embedded Sparkle framework or linked slice.")
    elif framework.exists() or "Sparkle.framework/" in linked or any(k.startswith("SU") for k in info):
        sys.exit("Found Sparkle in a store build.")
    for key, value in expected.items():
        if info.get(key) != value:
            sys.exit(f"Unexpected {key} in {app.name}.")
    if not (contents / "Resources/AppIcon.icns").is_file():
        sys.exit("Missing compiled app icon.")

    if signed:
        entitlements = plistlib.loads(signed.read_bytes())
        if entitlements.get("com.apple.security.app-sandbox") is not True:
            sys.exit("Missing App Sandbox entitlement.")
        if direct_key is not None:
            if set(entitlements.get(MACH_LOOKUP, [])) != {f"{BUNDLE_ID}-spks", f"{BUNDLE_ID}-spki"}:
                sys.exit("Missing Sparkle sandbox exceptions.")
        else:
            allowed = plistlib.loads(profile.read_bytes())["Entitlements"]
            identifier = allowed.get("com.apple.application-identifier", allowed.get("application-identifier"))
            if MACH_LOOKUP in entitlements or entitlements.get("com.apple.application-identifier") != identifier:
                sys.exit("Unexpected App Store entitlements.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--direct-key")
    parser.add_argument("--signed", type=Path)
    parser.add_argument("--profile", type=Path)
    args = parser.parse_args()
    verify_app(args.app, args.direct_key, args.signed, args.profile)
