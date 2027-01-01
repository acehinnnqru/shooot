"""Add Sparkle's settings and sandbox exceptions only to GitHub downloads."""

import base64
from pathlib import Path
import plistlib
import sys

BUNDLE_ID = "com.acehinnnqru.Shooot"
FEED_URL = "https://acehinnnqru.github.io/shooot/appcast.xml"
MACH_LOOKUP = "com.apple.security.temporary-exception.mach-lookup.global-name"


def settings(public_key):
    if len(base64.b64decode(public_key, validate=True)) != 32:
        raise ValueError("Expected a 32-byte Sparkle public key.")
    return {
        "SUFeedURL": FEED_URL,
        "SUPublicEDKey": public_key,
        "SUEnableInstallerLauncherService": True,
        "SUEnableDownloaderService": True,
        "SUEnableAutomaticChecks": True,
        "SUAutomaticallyUpdate": True,
        "SUVerifyUpdateBeforeExtraction": True,
        "SURequireSignedFeed": True,
        "SURequireFeedBundleIdentifier": True,
        "SUAllowsPackageUpdates": False,
    }


def configure(directory, public_key):
    info = plistlib.loads(Path("Shooot/Info.plist").read_bytes())
    info.update(settings(public_key))
    entitlements = plistlib.loads(Path("Shooot/Shooot.entitlements").read_bytes())
    entitlements[MACH_LOOKUP] = ["$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki"]
    (directory / "Direct.plist").write_bytes(plistlib.dumps(info))
    (directory / "Direct.entitlements").write_bytes(plistlib.dumps(entitlements))


if __name__ == "__main__":
    configure(Path(sys.argv[1]), sys.argv[2])
