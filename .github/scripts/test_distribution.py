"""Exercise the signing and publication scripts without real keys or network access."""

import base64
from datetime import datetime, timedelta
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

from test_testflight import BUNDLE, CERTIFICATE, IDENTITY, PROFILE_UUID, TEAM
from updates import MACH_LOOKUP, settings
from version import PROJECT, read_versions


# Keep every side effect inside the fixture, including the runner's home directory.
TOOLS = r'''
security() {
  echo "$1" >> "$HOME/events"
  case "$1" in
    list-keychains)
      if [[ "$#" == 3 ]]; then
        echo '    "/original/login keychain"'
      elif [[ "$#" == 5 && "$5" == '/original/login keychain' ]]; then
        echo restored >> "$HOME/events"
      fi ;;
    create-keychain) touch "$4" ;;
    import) [[ -s "$2" ]] && return "${IMPORT_STATUS:-0}" ;;
    find-identity) echo "$IDENTITIES" ;;
    cms) cat "$4" ;;
    delete-keychain) rm "$2" ;;
  esac
}
xcodebuild() {
  echo "diagnostic with $APPLE_API_KEY_ID" >&2
  echo "xcodebuild $*" >> "$HOME/events"
  if [[ "$1" == -exportArchive ]]; then
    cp "$7" "$HOME/export.plist"
    return "${UPLOAD_STATUS:-0}"
  fi
  local work app
  work="$(dirname "$keychain_path")"
  if [[ "${!#}" == archive ]]; then
    app="$work/Shooot.xcarchive/Products/Applications/Shooot.app"
  else
    app="$work/DerivedData/Build/Products/Release/Shooot.app"
  fi
  mkdir -p "$app/Contents/Resources"
  if [[ "${!#}" == archive ]]; then
    cp "$HOME/info.plist" "$app/Contents/Info.plist"
    cp "$work/profile.provisionprofile" "$app/Contents/embedded.provisionprofile"
    if [[ -n "${CHANGE_PROFILE:-}" ]]; then echo bad >> "$app/Contents/embedded.provisionprofile"; fi
  else
    cp "$HOME/direct.plist" "$app/Contents/Info.plist"
  fi
  touch "$app/Contents/Resources/AppIcon.icns"
  [[ "$(stat -f %Lp "$key_path")" == 600 ]]
}
xcrun() {
  echo "$*" >> "$HOME/events"
  if [[ "$1" == notarytool ]]; then
    printf '{"status":"%s"}\n' "${NOTARY_STATUS:-Accepted}"
  fi
}
ditto() {
  echo "ditto $*" >> "$HOME/events"
  if [[ "$1" == *.framework ]]; then
    mkdir -p "$2"
    touch "$2/Sparkle"
  fi
}
diskutil() { echo "diskutil $*" >> "$HOME/events"; }
codesign() {
  echo "codesign $*" >> "$HOME/events"
  if [[ "$1" == -d ]]; then
    if [[ "$*" == *.xcarchive/* ]]; then
      cat "$HOME/store.entitlements"
    else
      cat "$HOME/direct.entitlements"
    fi
  fi
}
spctl() { echo "spctl $*" >> "$HOME/events"; }
git() { echo tested; }
gh() {
  echo "$*" >> "$HOME/events"
  case "$1 $2" in
    "api "*) echo "${REMOTE_SHA:-tested}" ;;
    "release view") [[ -n "${DRAFT:-}" ]] && echo "$DRAFT" ;;
    "release upload") return "${ASSET_STATUS:-0}" ;;
  esac
}
source ".github/scripts/$1.sh"
'''


class DistributionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.runner = self.home / "temp"
        self.runner.mkdir()
        (self.home / "events").touch()
        lipo = self.home / "lipo"
        lipo.write_text('#!/bin/bash\necho "${ARCHS:-arm64 x86_64}"\n')
        lipo.chmod(0o755)
        otool = self.home / "otool"
        otool.write_text('#!/bin/bash\nif [[ "$*" != *.xcarchive/* || -n "${LEAK_SPARKLE:-}" ]]; then\n'
                         '  echo @rpath/Sparkle.framework/Versions/B/Sparkle\n'
                         '  echo @rpath/Sparkle.framework/Versions/B/Sparkle\nfi\n')
        otool.chmod(0o755)
        (self.home / "LICENSE").touch()
        public_key = base64.b64encode(bytes(range(32))).decode()
        version, build = read_versions(PROJECT.read_text())
        (self.home / "info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": BUNDLE, "CFBundleExecutable": "Shooot",
            "CFBundleShortVersionString": version, "CFBundleVersion": str(build),
            "CFBundleIconFile": "AppIcon",
        }))
        info = plistlib.loads((self.home / "info.plist").read_bytes())
        (self.home / "direct.plist").write_bytes(plistlib.dumps({**info, **settings(public_key)}))
        sandbox = {"com.apple.security.app-sandbox": True}
        (self.home / "direct.entitlements").write_bytes(plistlib.dumps({
            **sandbox, MACH_LOOKUP: [BUNDLE + "-spks", BUNDLE + "-spki"],
        }))
        (self.home / "store.entitlements").write_bytes(plistlib.dumps({
            **sandbox, "com.apple.application-identifier": f"{TEAM}.{BUNDLE}",
        }))
        self.profile = plistlib.dumps({
            "UUID": PROFILE_UUID, "TeamIdentifier": [TEAM], "Platform": ["OSX"],
            "ApplicationIdentifierPrefix": [TEAM], "DeveloperCertificates": [CERTIFICATE],
            "ExpirationDate": datetime.now() + timedelta(days=7),
            "Entitlements": {"com.apple.application-identifier": f"{TEAM}.{BUNDLE}"},
        })
        self.env = {
            "PATH": f"{self.home}:{os.environ['PATH']}", "HOME": str(self.home),
            "SPARKLE_DIR": str(self.home), "SPARKLE_PUBLIC_KEY": public_key,
            "RUNNER_TEMP": str(self.runner), "GITHUB_ACTIONS": "true",
            "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted",
            "RELEASE_TAG": f"v{version}", "GH_REPO": "example/shooot",
            "APPLE_TEAM_ID": TEAM, "APPLE_API_PRIVATE_KEY": "synthetic-private-key",
            "APPLE_API_KEY_ID": "synthetic-id", "APPLE_API_ISSUER_ID": "synthetic-issuer",
            "DEVELOPER_ID_CERTIFICATE_BASE64": "dGVzdA==", "DEVELOPER_ID_CERTIFICATE_PASSWORD": "password",
            "APP_STORE_CERTIFICATES_BASE64": "dGVzdA==", "APP_STORE_CERTIFICATES_PASSWORD": "password",
            "APP_STORE_PROVISIONING_PROFILE_BASE64": base64.b64encode(self.profile).decode(),
            "IDENTITIES": '\n'.join([
                f'1) {IDENTITY} "Apple Distribution: Test ({TEAM})"',
                f'2) {"B"*40} "3rd Party Mac Developer Installer: Test ({TEAM})"',
                f'3) {"C"*40} "Developer ID Application: Test ({TEAM})"',
            ]),
        }

    def execute(self, script, status=0, **overrides):
        events = self.home / "events"
        events.write_text("")
        result = subprocess.run(["/bin/bash", "-c", TOOLS, "fixture", script],
                                env={**self.env, **overrides}, text=True, capture_output=True)
        log = events.read_text()
        self.assertEqual(result.returncode, status, result.stdout + result.stderr + log)
        self.assertNotIn("synthetic-", result.stdout + result.stderr)
        self.assertEqual(list(self.runner.glob("shooot.*")), [])
        if "create-keychain" in log:
            self.assertIn("restored\ndelete-keychain", log)
        return log

    def test_refuses_unsupported_runners_and_missing_secrets_before_import(self):
        for script in ("release-macos", "upload-testflight"):
            for overrides in ({"GITHUB_ACTIONS": ""}, {"RUNNER_ENVIRONMENT": "self-hosted"},
                              {"APPLE_API_PRIVATE_KEY": ""}):
                self.assertEqual(self.execute(script, 1, **overrides), "")

    def test_import_and_identity_failures_clean_up_without_building(self):
        self.assertNotIn("xcodebuild", self.execute("release-macos", 42, IMPORT_STATUS="42"))
        for identities in ("", self.env["IDENTITIES"].replace(TEAM, "WRONGTEAM"),
                           self.env["IDENTITIES"] + "\n" + self.env["IDENTITIES"]):
            for script in ("release-macos", "upload-testflight"):
                self.assertNotIn("xcodebuild", self.execute(script, 1, IDENTITIES=identities))

    def test_upload_uses_store_profile_and_preserves_build(self):
        log = self.execute("upload-testflight")
        self.assertIn("PROVISIONING_PROFILE_SPECIFIER=" + PROFILE_UUID, log)
        self.assertIn("CODE_SIGN_IDENTITY=" + IDENTITY, log)
        self.assertIn("-exportArchive", log)
        options = plistlib.loads((self.home / "export.plist").read_bytes())
        self.assertEqual(options["provisioningProfiles"], {BUNDLE: PROFILE_UUID})
        self.assertFalse(options["manageAppVersionAndBuildNumber"])
        self.assertEqual(list(self.home.rglob("*.provisionprofile")), [])

    def test_store_archive_rejects_sparkle_or_mismatched_profile(self):
        for options in ({"LEAK_SPARKLE": "yes"}, {"CHANGE_PROFILE": "yes"}):
            self.assertNotIn("-exportArchive", self.execute("upload-testflight", 1, **options))

    def test_direct_signing_precedes_notarization_and_checks_actual_config(self):
        log = self.execute("release-macos")
        self.assertIn("SHOOOT_DIRECT", log)
        for target in ("Installer.xpc", "Downloader.xpc", "Autoupdate", "Updater.app"):
            self.assertLess(log.index(target), log.index("notarytool"))
        other = base64.b64encode(os.urandom(32)).decode()
        self.assertNotIn("notarytool", self.execute("release-macos", 1, SPARKLE_PUBLIC_KEY=other))
        (self.home / "direct.entitlements").write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True}))
        self.assertNotIn("notarytool", self.execute("release-macos", 1))

    def test_upload_failure_preserves_existing_profile(self):
        existing = self.home / "Library/MobileDevice/Provisioning Profiles" / f"{PROFILE_UUID}.provisionprofile"
        existing.parent.mkdir(parents=True)
        existing.write_bytes(self.profile)
        self.execute("upload-testflight", 13, UPLOAD_STATUS="13")
        self.assertEqual(list(self.home.rglob("*.provisionprofile")), [existing])
        existing.write_bytes(b"different")
        self.assertNotIn("xcodebuild", self.execute("upload-testflight", 1))
        self.assertEqual(existing.read_bytes(), b"different")

    def test_incomplete_binaries_are_not_distributed(self):
        self.assertNotIn("-exportArchive", self.execute("upload-testflight", 1, ARCHS="arm64"))
        self.assertNotIn("notarytool", self.execute("release-macos", 1, ARCHS="arm64"))

    def test_notarization_gates_packaging_and_checks_both_assets(self):
        self.assertNotIn("diskutil", self.execute("release-macos", 1, NOTARY_STATUS="Invalid"))
        log = self.execute("release-macos")
        self.assertEqual(log.count("notarytool submit"), 2)
        self.assertEqual(log.count("stapler validate"), 3)
        self.assertIn("-universal.dmg", log)
        self.assertIn("-universal.zip", log)
        self.assertLess(log.index("stapler staple"), log.index("diskutil image create from"))

    def test_publishes_only_after_both_assets_and_only_from_a_draft(self):
        for options in ({"REMOTE_SHA": "moved"}, {"DRAFT": "false"}):
            self.assertNotIn("release upload", self.execute("publish-release", 1, **options))
        self.assertNotIn("release edit", self.execute("publish-release", 17, ASSET_STATUS="17"))
        log = self.execute("publish-release", DRAFT="true")
        self.assertNotIn("release create", log)
        self.assertLess(log.index("release upload"), log.index("release edit"))
        self.assertIn("--prerelease=false", log)
        log = self.execute("publish-release", RELEASE_TAG="v0.1.0-alpha.1")
        self.assertIn("--draft --generate-notes", log)
        self.assertIn("--draft=false --prerelease --latest=false", log)
        for ext in ("zip", "dmg", "dmg.sig"):
            self.assertIn(f"Shooot-v0.1.0-alpha.1-universal.{ext}", log)


if __name__ == "__main__":
    unittest.main()
