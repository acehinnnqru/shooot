"""Exercise the same base-to-merge diff used by pull request CI."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


CHANGES = Path(__file__).with_name("ci-changes.sh").resolve()


class CIChangesTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name)
        self.env = {"PATH": os.environ["PATH"], "HOME": temp.name,
                    "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull}
        self.git("init", "-q")
        self.commit("Shooot/App.swift")
        self.base = self.git("rev-parse", "HEAD")

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Test", "-c", "user.email=test@example.org", *args],
            cwd=self.repo, env=self.env, text=True,
        ).strip()

    def commit(self, *paths):
        for path in paths:
            file = self.repo / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text("content")
        self.git("add", "-A")
        self.git("commit", "-qm", "Change files")

    def skips(self, base):
        result = subprocess.run(["bash", CHANGES, base], cwd=self.repo, env=self.env,
                                check=True, text=True, capture_output=True)
        return set(result.stdout.splitlines())

    def test_docs_and_metadata_skip_all_tests(self):
        self.commit("README.md", "AGENTS.md", "docs/images/shot.png", "docs/screenshots/Scene.swift",
                    ".gitignore", "LICENSE")
        self.assertEqual(self.skips(self.base), {"skip_app=true", "skip_tooling=true"})

    def test_workflows_and_release_tools_still_run_tooling_checks(self):
        self.commit("docs/RELEASING.md", ".github/workflows/ci.yml", ".github/scripts/version.py",
                    ".github/scripts/prepare-version.sh", ".github/scripts/test_version.py")
        self.assertEqual(self.skips(self.base), {"skip_app=true"})

    def test_full_pr_includes_earlier_changes_and_moves_out_of_the_app(self):
        self.git("mv", "Shooot/App.swift", "README.md")
        self.commit()
        self.commit("docs/guide.md")
        self.assertEqual(self.skips(self.base), set())

    def test_build_inputs_tests_and_unknown_files_run_everything(self):
        for path in ("Shooot/Assets.xcassets/Contents.json", "Tests/Tests.swift",
                     "Shooot.xcodeproj/project.pbxproj", ".github/scripts/build-direct.sh",
                     ".github/scripts/updates.py", "new-file"):
            with self.subTest(path=path):
                base = self.git("rev-parse", "HEAD")
                self.commit(path)
                self.assertEqual(self.skips(base), set())

    def test_unavailable_base_runs_everything(self):
        for base in ("", "0" * 40):
            self.assertEqual(self.skips(base), set())


if __name__ == "__main__":
    unittest.main()
