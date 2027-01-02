#!/usr/bin/env python3
"""Regression tests for release progression, tag history, and version consistency."""

from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import version
from version import ReleaseRecord, bump_versions, check_tag, next_base, parse_tag, read_versions, validate_history


SOURCE = """// Project metadata must stay unchanged.
Debug = {
    MARKETING_VERSION = 1.9.9;
    CURRENT_PROJECT_VERSION = 42;
    DEVELOPMENT_TEAM = EXAMPLE;
};
Release = {
    MARKETING_VERSION = 1.9.9;
    CURRENT_PROJECT_VERSION = 42;
    DEVELOPMENT_TEAM = EXAMPLE;
};
"""


def record(tag, build, tag_only=False):
    return ReleaseRecord(parse_tag(tag), build, tag_only)


def source_for(release):
    return SOURCE.replace("1.9.9", release.release.version).replace("= 42;", f"= {release.build};")


class VersionTests(unittest.TestCase):
    def test_numeric_bumps_reset_lower_components(self):
        for kind, expected in (("patch", (1, 9, 10)), ("minor", (1, 10, 0)), ("major", (2, 0, 0))):
            with self.subTest(kind=kind):
                self.assertEqual(next_base((1, 9, 9), kind), expected)

    def test_first_release_uses_existing_project_version(self):
        for channel in version.CHANNELS:
            with self.subTest(channel=channel):
                updated, result = bump_versions(SOURCE, "major", channel, [])
                expected = "v1.9.9" + ("" if channel == "stable" else f"-{channel}.1")
                self.assertEqual(result.release.tag, expected)
                self.assertEqual(read_versions(updated), ("1.9.9", 43))

    def test_stable_release_opens_next_cycle(self):
        for kind, expected in (("patch", "1.9.10"), ("minor", "1.10.0"), ("major", "2.0.0")):
            for channel in version.CHANNELS:
                with self.subTest(kind=kind, channel=channel):
                    updated, result = bump_versions(SOURCE, kind, channel, [record("v1.9.9", 42)])
                    self.assertEqual(read_versions(updated), (expected, 43))
                    suffix = "" if channel == "stable" else f"-{channel}.1"
                    self.assertEqual(result.release.tag, "v" + expected + suffix)

    def test_promotion_keeps_the_version_and_next_cycle_resets_test_number(self):
        source = SOURCE
        history = [record("v1.9.9", 42)]
        steps = [
            ("test", "v1.9.10-test.1"),
            ("test", "v1.9.10-test.2"),
            ("stable", "v1.9.10"),
            ("test", "v1.9.11-test.1"),
        ]
        for build, (channel, tag) in enumerate(steps, 43):
            # A major selection is ignored while testing the current version.
            kind = "major" if build in (44, 45) else "patch"
            updated, result = bump_versions(source, kind, channel, history)
            self.assertEqual(result.release.tag, tag)
            self.assertEqual(read_versions(updated), (tag[1:].split("-")[0], build))
            self.assertEqual(check_tag(updated, tag, history), result)
            history.append(result)
            if channel == "stable":
                source = updated

    def test_first_tag_only_cycle_and_migration_from_inline_test(self):
        for history in ([], [record("v1.9.9-test.1", 42)]):
            _, first = bump_versions(SOURCE, "major", "test", history)
            tag = "v1.9.9-test.2" if history else "v1.9.9-test.1"
            self.assertEqual(first, record(tag, 43, tag_only=True))
            _, second = bump_versions(SOURCE, "patch", "test", history + [first])
            self.assertEqual(second.release.test_number, first.release.test_number + 1)
            _, stable = bump_versions(SOURCE, "minor", "stable", history + [first, second])
            self.assertEqual(stable, record("v1.9.9", 45))

    def test_tag_only_version_must_not_land_on_the_branch(self):
        history = [record("v1.9.9", 42), record("v1.10.0-test.1", 43, tag_only=True)]
        for channel in version.CHANNELS:
            with self.assertRaisesRegex(ValueError, "latest release tag"):
                bump_versions(source_for(history[-1]), "patch", channel, history)

    def test_stable_can_ship_without_test_releases(self):
        source, first = bump_versions(SOURCE, "major", "stable", [])
        self.assertEqual(first, record("v1.9.9", 43))
        _, second = bump_versions(source, "minor", "stable", [first])
        self.assertEqual(second, record("v1.10.0", 44))

    def test_only_test_and_stable_are_supported(self):
        self.assertEqual(version.CHANNELS, ("test", "stable"))
        for channel in ("alpha", "beta", "rc"):
            with self.subTest(channel=channel):
                with self.assertRaises(ValueError):
                    parse_tag(f"v1.9.9-{channel}.1")
                with self.assertRaises(ValueError):
                    bump_versions(SOURCE, "patch", channel, [])

    def test_numeric_sequence_ordering(self):
        tags = ["v1.0.0-test.10", "v1.0.1-test.1", "v1.0.0", "v1.0.0-test.9"]
        self.assertEqual([item.tag for item in sorted(map(parse_tag, tags))], [
            "v1.0.0-test.9", "v1.0.0-test.10", "v1.0.0", "v1.0.1-test.1",
        ])

    def test_only_version_settings_change_in_all_configurations(self):
        updated, _ = bump_versions(SOURCE, "patch", "test", [record("v1.9.9", 42)])
        self.assertEqual(updated.replace("1.9.10", "1.9.9").replace("= 43;", "= 42;"), SOURCE)
        self.assertEqual(updated.count("MARKETING_VERSION = 1.9.10;"), 2)
        self.assertEqual(updated.count("CURRENT_PROJECT_VERSION = 43;"), 2)

    def test_repository_drift_is_rejected(self):
        for altered in (SOURCE.replace("1.9.9", "1.9.10"), SOURCE.replace("= 42;", "= 43;")):
            with self.subTest(source=altered):
                with self.assertRaisesRegex(ValueError, "latest release tag"):
                    bump_versions(altered, "patch", "test", [record("v1.9.9", 42)])

    def test_inconsistent_configurations_are_rejected(self):
        for setting, replacement in (("1.9.9", "1.9.8"), ("= 42;", "= 41;")):
            with self.subTest(setting=setting):
                with self.assertRaises(ValueError):
                    read_versions(SOURCE.replace(setting, replacement, 1))

    def test_missing_or_noncanonical_settings_are_rejected(self):
        for name in ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION"):
            with self.subTest(name=name):
                with self.assertRaises(ValueError):
                    read_versions("\n".join(line for line in SOURCE.splitlines() if name not in line))
        for old, new in (("1.9.9", "01.9.9"), ("1.9.9", "1.9.9-test.1"), ("= 42;", "= 0;"), ("= 42;", "= 1.2;")):
            with self.subTest(new=new):
                with self.assertRaises(ValueError):
                    read_versions(SOURCE.replace(old, new))

    def test_malformed_or_unsupported_tags_are_rejected(self):
        for tag in ("1.0.0", "v01.0.0", "v1.0.0-test", "v1.0.0-test.0", "v1.0.0-test.01",
                    "v1.0.0-preview.1", "v1.0.0-test.1.2", "v1.0.0-test..1", "v1.0.0-stable",
                    "v1.0.0/foo", "v1.0.0;echo bad"):
            with self.subTest(tag=tag):
                with self.assertRaises(ValueError):
                    parse_tag(tag)

    def test_invalid_history_is_rejected(self):
        histories = [
            [record("v1.9.9-test.2", 42)],
            [record("v1.9.9-test.1", 42), record("v1.9.9-test.3", 43)],
            [record("v1.9.9-test.1", 42), record("v1.9.9", 44)],
            [record("v1.9.9-test.1", 42), record("v1.9.10-test.1", 43)],
            [record("v1.9.9-test.1", 42), record("v1.9.10", 43)],
            [record("v1.9.9", 42), record("v1.9.11", 43)],
            [record("v1.9.9", 42), record("v1.9.9-test.1", 43)],
            [record("v1.9.9", 42), record("v1.9.10-test.2", 43)],
            [record("v1.9.9-test.1", 42), record("v1.9.9-test.1", 43)],
        ]
        for history in histories:
            with self.subTest(history=history):
                with self.assertRaises(ValueError):
                    validate_history(history)

    def test_manually_created_tags_must_be_next_in_sequence(self):
        prior = record("v1.9.9-test.1", 41)
        self.assertEqual(check_tag(SOURCE, "v1.9.9-test.2", [prior]).build, 42)
        self.assertEqual(check_tag(SOURCE, "v1.9.9", [prior]).build, 42)
        with self.assertRaises(ValueError):
            check_tag(SOURCE, "v1.9.9-test.3", [prior])
        with self.assertRaises(ValueError):
            check_tag(SOURCE, "v2.0.0", [])
        with self.assertRaises(ValueError):
            check_tag(SOURCE, "v1.9.9", [record("v1.9.9-test.1", 42)])

    def test_old_existing_tag_can_be_retried_after_new_release(self):
        older = record("v1.9.9-test.1", 41)
        newer = record("v1.9.9", 42)
        self.assertEqual(check_tag(source_for(older), older.release.tag, [older, newer]), older)
        with self.assertRaises(ValueError):
            check_tag(SOURCE, older.release.tag, [older, newer])
        with self.assertRaises(ValueError):
            check_tag(SOURCE, "v1.9.9-test.2", [older, newer])

    def test_tag_history_loads_committed_versions_in_numeric_order(self):
        first = record("v1.9.9-test.1", 41)
        second = record("v1.9.9", 42)

        def fake_git(*arguments):
            if arguments[0] == "tag":
                return "v1.9.9\nv1.9.9-test.1"
            return source_for(first if "-test." in arguments[1] else second)
        with patch("version.git", side_effect=fake_git):
            self.assertEqual(version.load_history(version.PROJECT), [first, second])
        with patch("version.git", side_effect=["v2.0.0", SOURCE]):
            with self.assertRaisesRegex(ValueError, "committed project version"):
                version.load_history(version.PROJECT)

    def test_release_history_must_follow_git_ancestry(self):
        history = [record("v1.9.9-test.1", 41), record("v1.9.9", 42)]
        with patch("version.git") as git:
            version.verify_ancestry(history)
            self.assertEqual(git.call_args_list[0].args, (
                "merge-base", "--is-ancestor", "refs/tags/v1.9.9-test.1", "refs/tags/v1.9.9",
            ))
            self.assertEqual(git.call_args_list[1].args, (
                "merge-base", "--is-ancestor", "refs/tags/v1.9.9", "HEAD",
            ))
        with patch("version.git", side_effect=subprocess.CalledProcessError(1, ["git", "merge-base"])):
            with self.assertRaises(subprocess.CalledProcessError):
                version.verify_ancestry(history)

    def test_rejects_invalid_test_sources_and_unrelated_changes(self):
        test = record("v1.10.0-test.1", 43, tag_only=True)
        tags = test.release.tag + " parent"
        content = source_for(test)
        path = str(version.PROJECT)
        for replies in ([tags, content, "other"], [tags, content, "parent other"],
                        [tags, content, "parent", SOURCE, path + "\nextra-file"],
                        [tags, content + "// unrelated edit", "parent", SOURCE, path],
                        [tags, content, "parent", SOURCE, path, "mode change 100644 => 100755"],
                        ["v1.10.0 parent", content]):
            with patch("version.git", side_effect=replies), self.assertRaises(ValueError):
                version.load_history(version.PROJECT)

    def test_stable_and_inline_tests_must_be_on_main(self):
        for release in (record("v1.9.9", 42), record("v1.9.9-test.1", 42)):
            with patch("version.git", return_value="refs/remotes/origin/dev"):
                with self.assertRaisesRegex(ValueError, "origin/main"):
                    version.verify_release_source(release)

    def test_dev_source_must_be_merged_before_promotion_and_remains_retryable(self):
        with tempfile.TemporaryDirectory() as directory:
            env = {"PATH": os.environ["PATH"], "HOME": directory,
                   "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}

            def git(*args):
                command = ["git", "-c", "user.name=Test", "-c", "user.email=test@example.org", *args]
                return subprocess.check_output(command, cwd=directory, env=env, text=True).strip()

            def run(*args, error=None):
                command = [sys.executable, "-B", str(Path(version.__file__).resolve()), *args]
                result = subprocess.run(command, cwd=directory, env=env, text=True, capture_output=True)
                if error:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(error, result.stderr)
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    return json.loads(result.stdout)

            git("init", "-q")
            project = Path(directory) / version.PROJECT
            project.parent.mkdir()
            project.write_text(SOURCE)
            git("add", str(version.PROJECT))
            git("commit", "-qm", "Legacy version")
            git("tag", "v1.9.9-test.1")
            main, dev = "refs/remotes/origin/main", "refs/remotes/origin/dev"
            git("update-ref", main, "HEAD")
            git("commit", "-qm", "Feature", "--allow-empty")
            parent = git("rev-parse", "HEAD")
            tag = run("bump", "minor", "--source", parent)["tag"]
            self.assertEqual(tag, "v1.9.9-test.2")
            git("commit", "-qam", "Version", "-m", f"Shooot-Test-Source: {parent}")
            git("tag", tag)
            run("check", tag, "--release", error="origin/dev")
            git("update-ref", dev, parent)
            run("check", tag, "--release")
            project.write_text(SOURCE)
            stable = ("bump", "patch", "--channel", "stable", "--source", main)
            run(*stable, error="Merge the source")
            git("update-ref", main, parent)
            git("update-ref", "-d", dev)
            self.assertEqual(run(*stable)["build"], 44)
            git("restore", str(version.PROJECT))
            run("check", tag, "--release")

    def test_cli_defaults_to_test_and_emits_exact_tag_and_message(self):
        with tempfile.TemporaryDirectory(prefix="shooot-version-test-") as directory:
            project = Path(directory) / "project.pbxproj"
            output = Path(directory) / "github-output"
            project.write_text(SOURCE)
            arguments = ["version.py", "bump", "minor", "--project", str(project), "--github-output", str(output)]
            with patch.object(sys, "argv", arguments), patch("version.load_history", return_value=[record("v1.9.9", 42)]), patch("version.verify_ancestry"), redirect_stdout(io.StringIO()) as printed:
                version.main()
            self.assertEqual(read_versions(project.read_text()), ("1.10.0", 43))
            self.assertEqual(json.loads(printed.getvalue())["tag"], "v1.10.0-test.1")
            outputs = dict(line.split("=", 1) for line in output.read_text().splitlines())
            self.assertEqual(outputs["message"], "chore(release): bump version to 1.10.0-test.1")
            self.assertEqual(outputs["build"], "43")

    def test_rejected_cli_request_does_not_write_project_or_outputs(self):
        with tempfile.TemporaryDirectory(prefix="shooot-version-test-") as directory:
            project = Path(directory) / "project.pbxproj"
            output = Path(directory) / "github-output"
            project.write_text(SOURCE)
            arguments = ["version.py", "bump", "patch", "--channel", "test", "--project", str(project), "--github-output", str(output)]
            with patch.object(sys, "argv", arguments), patch("version.load_history", return_value=[record("v1.9.9-test.1", 41)]), patch("version.verify_ancestry"), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as error:
                    version.main()
                self.assertEqual(error.exception.code, 2)
            self.assertEqual(project.read_text(), SOURCE)
            self.assertFalse(output.exists())

    def test_read_cli_does_not_need_tag_history(self):
        result = subprocess.run([sys.executable, str(Path(__file__).with_name("version.py")), "read"], capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout)["version"], read_versions(version.PROJECT.read_text())[0])


if __name__ == "__main__":
    unittest.main()
