#!/usr/bin/env python3
"""Sign a Shooot disk image or regenerate the stable feed from GitHub Releases."""

import base64
from datetime import datetime
from email.utils import format_datetime
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from xml.etree import ElementTree as ET

from updates import BUNDLE_ID
from version import CHANNELS, PROJECT, TAG, git, parse_tag, read_versions


SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def dmg_name(tag):
    return f"Shooot-{tag}-universal.dmg"


def latest_stable(releases, expected_tag):
    """A retry for an older tag must still publish the newest stable release."""
    stable = {}
    for entry in releases:
        tag = entry["tag_name"]
        if entry["draft"] or entry["prerelease"] or not TAG.fullmatch(tag):
            continue
        version = parse_tag(tag)
        if CHANNELS[version.stage] == "stable":
            stable[version] = entry

    expected = parse_tag(expected_tag)
    if expected not in stable:
        raise ValueError("Expected stable release is not published")
    latest = max(stable)
    # Never silently fall back to an older image if the latest upload is incomplete.
    for version in {expected, latest}:
        name = dmg_name(version.tag)
        assets = {asset["name"] for asset in stable[version]["assets"]}
        if not {name, name + ".sig"} <= assets:
            raise ValueError(f"Missing disk image or signature for {version.tag}")
    return latest, stable[latest]


def feed(version, entry, build, signature, size, url, bundle_id=BUNDLE_ID):
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Shooot"
    ET.SubElement(channel, f"{{{SPARKLE}}}bundleIdentifier").text = bundle_id
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Shooot {version.label}"
    published = datetime.fromisoformat(entry["published_at"].replace("Z", "+00:00"))
    ET.SubElement(item, "pubDate").text = format_datetime(published, usegmt=True)
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = str(build)
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = version.label
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "26.0"
    notes = ET.SubElement(item, "description", {f"{{{SPARKLE}}}format": "markdown"})
    notes.text = entry.get("body") or f"Shooot {version.label}"
    ET.SubElement(item, "enclosure", {
        "url": url, "length": str(size), "type": "application/octet-stream",
        f"{{{SPARKLE}}}edSignature": signature,
    })
    ET.indent(rss)
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True)


def sparkle(key, *args):
    tool = Path(os.environ["SPARKLE_DIR"]) / "bin/sign_update"
    return subprocess.run([tool, "--ed-key-file", "-", *args], input=key + "\n",
                          capture_output=True, text=True, check=True).stdout.strip()


def sign_disk_image(path, key):
    signature = sparkle(key, "-p", path)
    sparkle(key, "--verify", path, signature)
    path.with_suffix(".dmg.sig").write_text(signature + "\n")
    return signature


def publish(path, key, expected_tag):
    repo = os.environ["GH_REPO"]
    pages = json.loads(subprocess.check_output([
        "gh", "api", "--paginate", "--slurp", f"repos/{repo}/releases?per_page=100",
    ]))
    version, entry = latest_stable((entry for page in pages for entry in page), expected_tag)
    tag = version.tag
    base, build = read_versions(git("show", f"refs/tags/{tag}:{PROJECT}"))
    if base != version.version:
        raise ValueError(f"Project version does not match {tag}")

    with tempfile.TemporaryDirectory() as work:
        disk = Path(work) / dmg_name(tag)
        subprocess.run(["gh", "release", "download", tag, "--repo", repo, "--dir", work,
                        "--pattern", disk.name, "--pattern", disk.name + ".sig"], check=True)
        signature = disk.with_suffix(".dmg.sig").read_text().strip()
        if len(base64.b64decode(signature, validate=True)) != 64:
            raise ValueError("Invalid Sparkle signature")
        sparkle(key, "--verify", disk, signature)
        url = f"https://github.com/{repo}/releases/download/{tag}/{disk.name}"
        xml = Path(work) / "appcast.xml"
        xml.write_bytes(feed(version, entry, build, signature, disk.stat().st_size, url))
        sparkle(key, xml)
        sparkle(key, "--verify", xml)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(xml.read_bytes())


def main(target):
    key = os.environ.pop("SPARKLE_PRIVATE_KEY", "").strip()
    if not key:
        sys.exit("Missing Sparkle key")
    if target.suffix == ".dmg":
        sign_disk_image(target, key)
    elif target.name == "appcast.xml":
        publish(target, key, os.environ["RELEASE_TAG"])
    else:
        sys.exit("Expected a .dmg file or appcast.xml")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
