"""Run two sandboxed Shooot builds against a disposable, signed local update feed."""

from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import platform
import plistlib
import subprocess
import tempfile
from threading import Event, Thread
import time
import uuid


ROOT = Path(__file__).resolve().parents[1]
PRODUCT = "ShoootSparkleTest"


def run(*args, **options):
    subprocess.run(args, check=True, **options)


def info(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())


def build(work, identifier, number):
    derived = work / "DerivedData"
    run("xcodebuild", "-quiet", "-project", "Shooot.xcodeproj", "-scheme", "Shooot",
        "-configuration", "Release", "-destination", f"platform=macOS,arch={platform.machine()}",
        "-derivedDataPath", derived,
        "-scmProvider", "system", "-onlyUsePackageVersionsFromResolvedFile", "ONLY_ACTIVE_ARCH=YES",
        f"PRODUCT_NAME={PRODUCT}", f"PRODUCT_BUNDLE_IDENTIFIER={identifier}",
        f"CURRENT_PROJECT_VERSION={number}", f"MARKETING_VERSION=0.1.{number}",
        f"SPARKLE_PUBLIC_ED_KEY={(work / 'public').read_text()}", "build", cwd=ROOT)
    app = work / str(number) / f"{PRODUCT}.app"
    run("ditto", derived / "Build/Products/Release" / app.name, app)
    if info(app)["CFBundleIdentifier"] != identifier or info(app)["CFBundleVersion"] != str(number):
        raise RuntimeError("Unexpected test bundle or build number")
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
        if process.poll() is not None or info(app)["CFBundleVersion"] != "1":
            raise RuntimeError("Shooot should keep running build 1 until quit")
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
    installed = build(work, identifier, 1)
    update = build(work, identifier, 2)
    site = work / "site"
    site.mkdir()
    run("diskutil", "image", "create", "from", "--volumeName", PRODUCT, "--format", "UDZO",
        update.parent, site / "Shooot.dmg")
    tools = work / "DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
    feed = site / "appcast.xml"
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(FeedHandler, directory=site)) as server:
        server.checked, server.downloaded = Event(), Event()
        run(tools / "generate_appcast", "--ed-key-file", work / "private",
            "--download-url-prefix", f"http://127.0.0.1:{server.server_port}/", site)
        run(tools / "sign_update", "--ed-key-file", work / "private", "--verify", feed)
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            signed = feed.read_bytes()
            # Edit the signed XML itself. Sparkle ignores comments appended after the signature.
            changed = signed.replace(b"<title>0.1.2</title>", b"<title>0.1.3</title>")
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
        if info(installed)["CFBundleVersion"] == "2":
            break
        time.sleep(0.25)
    else:
        raise RuntimeError("Build 2 was not installed on quit")
    run("codesign", "--verify", "--deep", "--strict", installed)
    binary = Path("Contents/MacOS") / PRODUCT
    if (installed / binary).read_bytes() != (update / binary).read_bytes():
        raise RuntimeError("The installed executable does not match the signed update")
    print("PASS: Shooot upgraded from build 1 to build 2 on quit")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="ShoootSparkle-", dir="/tmp") as directory:
        test_upgrade(Path(directory))
