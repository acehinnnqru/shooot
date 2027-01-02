#!/usr/bin/env python3
"""Plan test and stable releases from repository tags."""

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import re
import subprocess


PROJECT = Path("Shooot.xcodeproj/project.pbxproj")
CHANNELS = ("test", "stable")
NUMBER = r"(0|[1-9][0-9]*)"
VERSION = re.compile(rf"{NUMBER}\.{NUMBER}\.{NUMBER}")
TAG = re.compile(rf"v{VERSION.pattern}(?:-test\.([1-9][0-9]*))?")


@dataclass(frozen=True, order=True)
class ReleaseVersion:
    base: tuple[int, int, int]
    # For a given base, test builds sort numerically before the stable tag.
    stable: bool
    test_number: int = 0

    @property
    def version(self):
        return ".".join(map(str, self.base))

    @property
    def label(self):
        return self.version if self.stable else f"{self.version}-test.{self.test_number}"

    @property
    def tag(self):
        return "v" + self.label


@dataclass(frozen=True)
class ReleaseRecord:
    release: ReleaseVersion
    build: int
    # New test tags point at a version-only child of the tested dev commit.
    tag_only: bool = False

    @property
    def source(self):
        ref = f"refs/tags/{self.release.tag}"
        return ref + "^" if self.tag_only else ref


def parse_tag(tag):
    match = TAG.fullmatch(tag)
    if not match:
        raise ValueError(f"Invalid release tag {tag!r}. Use v1.0.0 or v1.0.0-test.1.")
    base = tuple(map(int, match.group(1, 2, 3)))
    return ReleaseVersion(base, stable=match[4] is None, test_number=int(match[4] or 0))


def setting_pattern(name):
    return re.compile(rf"(?m)^(\s*{name}\s*=\s*)([^;\n]+)(;)")


def read_versions(source):
    values = []
    for name in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
        settings = {match[1].strip() for match in setting_pattern(name).findall(source)}
        if len(settings) != 1:
            raise ValueError(f"All Xcode configurations must have the same {name}.")
        values.append(settings.pop())
    version, build = values
    if not VERSION.fullmatch(version):
        raise ValueError("MARKETING_VERSION must be a version such as 1.0.0.")
    if not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError("CURRENT_PROJECT_VERSION must be a positive integer.")
    return version, int(build)


def next_base(base, kind):
    components = list(base)
    index = {"major": 0, "minor": 1, "patch": 2}[kind]
    components[index] += 1
    for following in range(index + 1, 3):
        components[following] = 0
    return tuple(components)


def validate_history(history):
    previous = None
    for record in history:
        current = record.release
        expected_test = 1
        if previous is not None:
            before = previous.release
            if record.build != previous.build + 1:
                raise ValueError(f"Build number for {current.tag} must follow {previous.build} by one.")
            if before.stable:
                if current.base not in {next_base(before.base, kind) for kind in ("patch", "minor", "major")}:
                    raise ValueError(f"{current.tag} must start the next patch, minor, or major version after {before.tag}.")
            else:
                if current.base != before.base:
                    raise ValueError(f"Release {before.version} as stable before starting another version.")
                expected_test = before.test_number + 1
        if not current.stable and current.test_number != expected_test:
            raise ValueError(f"Expected test number {expected_test} for {current.version}.")
        previous = record


def bump_versions(source, kind, channel, history):
    validate_history(history)
    version, build = read_versions(source)
    base = tuple(map(int, version.split(".")))
    if channel not in CHANNELS:
        raise ValueError("Choose test or stable.")
    test_number = 1 if channel == "test" else 0
    if history:
        previous = history[-1]
        # The branch still has its last stable or legacy inline test version.
        # A repository starting with tag-only tests retains its initial build.
        anchor = next((item for item in reversed(history) if not item.tag_only), None)
        expected = ((anchor.release.version, anchor.build) if anchor
                    else (history[0].release.version, history[0].build - 1))
        if (version, build) != expected:
            raise ValueError("Project version/build must match the latest release tag on the branch before bumping.")
        build = previous.build
        base = previous.release.base
        if previous.release.stable:
            base = next_base(base, kind)
        elif channel == "test":
            test_number = previous.release.test_number + 1
    release = ReleaseVersion(base, stable=channel == "stable", test_number=test_number)
    record = ReleaseRecord(release, build + 1, tag_only=channel == "test")
    validate_history([*history, record])
    return set_versions(source, record), record


def set_versions(source, record):
    for name, value in (("MARKETING_VERSION", record.release.version), ("CURRENT_PROJECT_VERSION", str(record.build))):
        source = setting_pattern(name).sub(lambda match: match[1] + value + match[3], source)
    return source


def check_tag(source, tag, history):
    release = parse_tag(tag)
    version, build = read_versions(source)
    if release.version != version:
        raise ValueError(f"Release tag {tag!r} must match the project version v{version}.")
    existing = next((record for record in history if record.release == release), None)
    if existing is not None and existing.build != build:
        raise ValueError("Project build number does not match the tagged release.")
    if existing is None and any(record.release > release for record in history):
        raise ValueError("A new release tag cannot precede an existing release.")
    # Old tags remain retryable even after newer versions have been released.
    preceding = [record for record in history if record.release < release]
    record = existing or ReleaseRecord(release, build, tag_only=not release.stable)
    validate_history([*preceding, record])
    return record


def git(*arguments):
    return subprocess.run(["git", *arguments], text=True, capture_output=True, check=True).stdout


def load_history(project):
    project_path = project.resolve().relative_to(Path.cwd().resolve()).as_posix()
    history = []
    tags = git("tag", "--list", "v*",
               "--format=%(refname:strip=2) %(trailers:key=Shooot-Test-Source,valueonly,separator=%x2C)")
    for line in tags.splitlines():
        tag, _, parent = line.partition(" ")
        release = parse_tag(tag)
        ref = f"refs/tags/{tag}"
        content = git("show", f"{ref}:{project_path}")
        version, build = read_versions(content)
        if version != release.version:
            raise ValueError(f"Tag {tag} does not match its committed project version.")
        record = ReleaseRecord(release, build, tag_only=bool(parent))
        if parent:
            if release.stable or git("log", "-1", "--format=%P", ref).split() != [parent]:
                raise ValueError(f"{tag} must identify its sole parent as the test source.")
            original = git("show", f"{parent}:{project_path}")
            changes = git("diff", "--name-only", "--no-renames", parent, ref).splitlines()
            # --summary also catches file mode changes hidden by --name-only.
            if (changes != [project_path] or set_versions(original, record) != content
                    or git("diff", "--summary", parent, ref)):
                raise ValueError(f"{tag} must change only the project version settings.")
        history.append(record)
    return sorted(history, key=lambda record: record.release)


def verify_ancestry(history, source="HEAD"):
    for before, after in zip(history, history[1:]):
        git("merge-base", "--is-ancestor", before.source, after.source)
    if history:
        latest = history[-1]
        try:
            git("merge-base", "--is-ancestor", latest.source, source)
        except subprocess.CalledProcessError as error:
            if error.returncode == 1 and latest.tag_only:
                raise ValueError(f"Merge the source of {latest.release.tag} into the release branch first.") from error
            raise


def verify_release_source(record):
    # A promoted test can be retried after the temporary dev branch is gone.
    branches = ["refs/remotes/origin/main"]
    if record.tag_only:
        branches.append("refs/remotes/origin/dev")
    refs = git("for-each-ref", "--format=%(refname)", "--contains", record.source, *branches).splitlines()
    if not set(branches).intersection(refs):
        raise ValueError(f"The source of {record.release.tag} must be on {' or '.join(branches)}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("read", "bump", "check"))
    parser.add_argument("value", nargs="?")
    parser.add_argument("--channel", choices=CHANNELS, default="test")
    checks = parser.add_mutually_exclusive_group()
    checks.add_argument("--source", default="HEAD", help="Commit being released before the version bump")
    checks.add_argument("--release", action="store_true", help="Require the tagged source to be on a release branch")
    parser.add_argument("--project", type=Path, default=PROJECT)
    parser.add_argument("--github-output", type=Path)
    args = parser.parse_args()
    if args.release and args.command != "check":
        parser.error("--release is only valid for check")
    try:
        source = args.project.read_text()
        if args.command == "read":
            version, build = read_versions(source)
            record = ReleaseRecord(parse_tag("v" + version), build)
        else:
            history = load_history(args.project)
            if args.command == "bump":
                if args.value not in ("major", "minor", "patch"):
                    parser.error("bump requires major, minor, or patch")
                verify_ancestry(history, args.source)
                updated, record = bump_versions(source, args.value, args.channel, history)
                args.project.write_text(updated)
            else:
                record = check_tag(source, args.value or "", history)
                verify_ancestry([item for item in history if item.release < record.release], args.source)
                if args.release:
                    verify_release_source(record)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        detail = error.stderr if isinstance(error, subprocess.CalledProcessError) else str(error)
        parser.error(detail or str(error))
    release = record.release
    result = {
        "version": release.version,
        "build": record.build,
        "tag": release.tag,
        "message": f"chore(release): bump version to {release.label}",
    }
    if args.github_output:
        with args.github_output.open("a") as output:
            for key, value in result.items():
                output.write(f"{key}={value}\n")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
