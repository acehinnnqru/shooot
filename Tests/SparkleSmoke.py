"""Run two sandboxed Shooot builds against a disposable, signed local update feed."""

from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import platform
import plistlib
import subprocess
import sys
import tempfile
from threading import Event, Thread
import time
import uuid


ROOT = Path(__file__).resolve().parents[1]
PRODUCT = "Shooot"
sys.path.insert(0, str(ROOT / ".github/scripts"))
import appcast
from version import parse_tag


# v0.1.0-test.2 and v0.1.0 share a marketing version. Only the build advances.
STABLE = parse_tag("v0.1.0")
TEST_BUILD = 3
STABLE_BUILD = 4


def run(*args, **options):
    subprocess.run(args, check=True, **options)


def info(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())


def build(work, identifier, number):
    derived = work / "DerivedData"
    run("bash", "-c", r"""
        source .github/scripts/build-direct.sh
        build_direct "$1" -quiet ARCHS="$2" PRODUCT_BUNDLE_IDENTIFIER="$3" \
          CURRENT_PROJECT_VERSION="$4" MARKETING_VERSION="$5"
        app="$1/DerivedData/Build/Products/Release/Shooot.app"
        # Use Xcode's chosen development identity for every nested helper.
        codesign -d --extract-certificates="$1/cert" "$app"
        identity="$(shasum -a 1 "$1/cert0" | cut -d ' ' -f 1)"
        sign_direct "$app" --sign "$identity"
        codesign --verify --deep --strict "$app"
    """, "smoke", work, platform.machine(), identifier, str(number), STABLE.version,
        env={**os.environ, "SPARKLE_PUBLIC_KEY": (work / "public").read_text()}, cwd=ROOT)
    app = work / str(number) / f"{PRODUCT}.app"
    run("ditto", derived / "Build/Products/Release" / app.name, app)
    metadata = info(app)
    if (metadata["CFBundleIdentifier"] != identifier or metadata["CFBundleVersion"] != str(number)
            or metadata["CFBundleShortVersionString"] != STABLE.version):
        raise RuntimeError("Unexpected test bundle, marketing version or build number")
    return app


def exercise(app, server, expect_update):
    server.checked.clear()
    server.downloaded.clear()
    # The feed override and empty shortcut map apply only to this process.
    url = f"http://127.0.0.1:{server.server_port}/appcast.xml"
    process = subprocess.Popen([app / "Contents/MacOS" / PRODUCT, "-SUFeedURL", url,
                                "-captureShortcuts", "<7b7d>", "-SULastCheckTime", "0"])
    try:
        if not server.checked.wait(20):
            raise RuntimeError("Shooot did not check the local feed")
        if server.downloaded.wait(20 if expect_update else 5) != expect_update:
            raise RuntimeError("Unexpected download behavior for the signed feed")
        if expect_update:
            time.sleep(8)  # Allow the installer XPC service to stage the disk image.
        if process.poll() is not None or info(app)["CFBundleVersion"] != str(TEST_BUILD):
            raise RuntimeError("Shooot should keep running the test build until quit")
        run("xcrun", "swift", "-", str(process.pid), info(app)["CFBundleIdentifier"], text=True, input="""
            import AppKit
            guard let pid = pid_t(CommandLine.arguments[1]),
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == CommandLine.arguments[2],
                  app.terminate() else { exit(1) }
        """)
        if process.wait(timeout=10) != 0:
            raise RuntimeError("Shooot did not quit cleanly")
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)


class FeedHandler(SimpleHTTPRequestHandler):
    def do_GET(self):
        super().do_GET()
        if self.path == "/appcast.xml":
            self.server.checked.set()
        if self.path == "/Shooot.dmg":
            self.server.downloaded.set()


def test_upgrade(work):
    identifier = f"local.Shooot.SparkleTest.{uuid.uuid4()}"
    run("xcrun", "swift", "-", cwd=work, text=True, input="""
        import CryptoKit
        import Foundation
        let key = Curve25519.Signing.PrivateKey()
        try key.rawRepresentation.base64EncodedData().write(to: URL(filePath: "private"))
        try key.publicKey.rawRepresentation.base64EncodedData().write(to: URL(filePath: "public"))
    """)
    if "SPARKLE_DIR" not in os.environ:
        os.environ["SPARKLE_DIR"] = str(work / "sparkle")
        run("bash", ".github/scripts/prepare-sparkle.sh", cwd=ROOT)
    key = (work / "private").read_text()
    public = subprocess.check_output(["xcrun", "swift", ".github/scripts/sparkle-public-key.swift"],
                                     input=key, text=True, cwd=ROOT).strip()
    if public != (work / "public").read_text():
        raise RuntimeError("Derived public key does not match test key")
    installed = build(work, identifier, TEST_BUILD)
    update = build(work, identifier, STABLE_BUILD)
    site = work / "site"
    site.mkdir()
    run("diskutil", "image", "create", "from", "--volumeName", PRODUCT, "--format", "UDZO",
        update.parent, site / "Shooot.dmg")
    disk = site / "Shooot.dmg"
    signature = appcast.sign_disk_image(disk, key)
    feed = site / "appcast.xml"
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(FeedHandler, directory=site)) as server:
        server.checked, server.downloaded = Event(), Event()
        release = {"published_at": "2026-01-01T00:00:00Z"}
        feed.write_bytes(appcast.feed(STABLE, release, STABLE_BUILD, signature, disk.stat().st_size,
                                      f"http://127.0.0.1:{server.server_port}/Shooot.dmg", identifier))
        appcast.sparkle(key, feed)
        appcast.sparkle(key, "--verify", feed)
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            signed = feed.read_bytes()
            # Edit the signed XML itself. Sparkle ignores comments appended after the signature.
            changed = signed.replace(f"<title>Shooot {STABLE.label}</title>".encode(), b"<title>Edited</title>")
            if changed == signed:
                raise RuntimeError("Missing test release title in the signed feed")
            feed.write_bytes(changed)
            exercise(installed, server, False)
            print("PASS: no download for a modified feed", flush=True)
            feed.write_bytes(signed)
            exercise(installed, server, True)
        finally:
            server.shutdown()

    for _ in range(80):
        if info(installed)["CFBundleVersion"] == str(STABLE_BUILD):
            break
        time.sleep(0.25)
    else:
        raise RuntimeError("Stable build was not installed on quit")
    run("codesign", "--verify", "--deep", "--strict", installed)
    binary = Path("Contents/MacOS") / PRODUCT
    if (installed / binary).read_bytes() != (update / binary).read_bytes():
        raise RuntimeError("The installed executable does not match the signed update")
    print(f"PASS: Shooot {STABLE.version} upgraded from build {TEST_BUILD} to {STABLE_BUILD} on quit")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="ShoootSparkle-", dir="/tmp") as directory:
        test_upgrade(Path(directory))
