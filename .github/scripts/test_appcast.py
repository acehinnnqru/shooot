"""Check stable release selection and signing without accessing GitHub or the keychain."""

import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET

import appcast
from version import parse_tag


def release(tag, **overrides):
    name = appcast.dmg_name(tag)
    return {
        "tag_name": tag, "draft": False, "prerelease": False,
        "published_at": "2027-01-01T00:00:00Z", "body": "Click <Save> & copy.",
        "assets": [{"name": name}, {"name": name + ".sig"}],
        **overrides,
    }


class AppcastTests(unittest.TestCase):
    def test_only_published_stable_releases_qualify(self):
        # A test tag must stay out of the feed even if GitHub marks it as stable.
        entries = [release("v2.0.0-test.1"), release("v2.0.0-test.2", prerelease=True)]
        entries.extend([release("v2.0.0", draft=True), release("v3.0.0", prerelease=True)])
        entries.append(release("v1.0.0"))
        self.assertEqual(appcast.latest_stable(entries, "v1.0.0")[0].tag, "v1.0.0")
        for entry in entries[:-1]:
            with self.assertRaises(ValueError):
                appcast.latest_stable(entries, entry["tag_name"])

    def test_missing_release_or_incomplete_upload_cannot_roll_back_feed(self):
        old = release("v1.0.0")
        with self.assertRaises(ValueError):
            appcast.latest_stable([old], "v1.0.1")
        for missing in (0, 1):
            latest = release("v1.0.1")
            latest["assets"].pop(missing)
            for expected in (old, latest):
                with self.assertRaises(ValueError):
                    appcast.latest_stable([old, latest], expected["tag_name"])

    @patch.dict(os.environ, GH_REPO="owner/shooot", RELEASE_TAG="v1.9.0", SPARKLE_PRIVATE_KEY="test-key")
    @patch("appcast.git", return_value="MARKETING_VERSION = 1.10.0;\nCURRENT_PROJECT_VERSION = 22;")
    @patch("appcast.subprocess.check_output")
    @patch("appcast.subprocess.run")
    @patch("appcast.sparkle")
    def test_retry_signs_newest_stable_with_tagged_build_number(self, sparkle, run, api, git):
        signature = base64.b64encode(bytes(64)).decode()
        latest = release("v1.10.0")
        api.return_value = json.dumps([[release("v1.9.0")], [latest]])

        def download(command, check):
            self.assertNotIn("SPARKLE_PRIVATE_KEY", os.environ)
            self.assertEqual(command[:6], ["gh", "release", "download", "v1.10.0", "--repo", "owner/shooot"])
            disk = Path(command[command.index("--dir") + 1]) / "Shooot-v1.10.0-universal.dmg"
            disk.write_bytes(b"disk image")
            disk.with_suffix(".dmg.sig").write_text(signature + "\n")

        run.side_effect = download
        with tempfile.TemporaryDirectory() as work:
            output = Path(work) / "pages/appcast.xml"
            appcast.main(output)
            channel = ET.parse(output).find("channel")
        git.assert_called_once_with("show", f"refs/tags/v1.10.0:{appcast.PROJECT}")
        self.assertEqual([args.args[1] == "--verify" for args in sparkle.call_args_list], [True, False, True])
        ns = {"s": appcast.SPARKLE}
        self.assertEqual(channel.findtext("s:bundleIdentifier", namespaces=ns), "com.acehinnnqru.Shooot")
        item, = channel.findall("item")
        self.assertIsNone(item.find("s:channel", ns))
        self.assertEqual(item.findtext("s:version", namespaces=ns), "22")
        self.assertEqual(item.findtext("s:shortVersionString", namespaces=ns), "1.10.0")
        self.assertEqual(item.findtext("s:minimumSystemVersion", namespaces=ns), "26.0")
        self.assertEqual(item.findtext("description"), latest["body"])
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get("url"),
                         "https://github.com/owner/shooot/releases/download/v1.10.0/Shooot-v1.10.0-universal.dmg")
        self.assertEqual(enclosure.get("length"), "10")
        self.assertEqual(enclosure.get(f"{{{appcast.SPARKLE}}}edSignature"), signature)

    @unittest.skipUnless(os.environ.get("SPARKLE_DIR"), "Set SPARKLE_DIR to run Sparkle signing tests")
    def test_sparkle_verifies_disk_and_feed_and_rejects_edits(self):
        key = base64.b64encode(os.urandom(32)).decode()
        with tempfile.TemporaryDirectory() as work:
            disk = Path(work) / appcast.dmg_name("v1.0.0")
            disk.write_bytes(b"disk image")
            signature = appcast.sign_disk_image(disk, key)
            self.assertEqual(disk.with_suffix(".dmg.sig").read_text().strip(), signature)
            xml = Path(work) / "appcast.xml"
            xml.write_bytes(appcast.feed(parse_tag("v1.0.0"), release("v1.0.0"), 2, signature,
                                         disk.stat().st_size, "https://example.org/shooot.dmg"))
            appcast.sparkle(key, xml)
            appcast.sparkle(key, "--verify", xml)
            disk.write_bytes(b"changed")
            xml.write_bytes(xml.read_bytes().replace(b"Click", b"Press"))
            with self.assertRaises(subprocess.CalledProcessError):
                appcast.sparkle(key, "--verify", disk, signature)
            with self.assertRaises(subprocess.CalledProcessError):
                appcast.sparkle(key, "--verify", xml)


if __name__ == "__main__":
    unittest.main()
