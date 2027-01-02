# Developing Shooot

## Topic pull requests

Use one temporary `dev` branch for the next release. Start each topic from
the latest remote `dev` when it exists, or from the latest remote `main`
between releases. This applies to features, routine fixes, refactors, docs
and CI changes.

1. [Validate locally](#validation), push your topic over SSH and check the
   remote again before opening a PR. If `dev` is absent, fetch the latest
   `main` and create `dev` with an empty lease. With an SSH `origin`, use
   `git fetch origin main` followed by
   `git push --force-with-lease=refs/heads/dev: origin FETCH_HEAD:refs/heads/dev`.
   The empty lease requires the remote branch to be absent. If another
   worktree created it first, fetch and reuse it. Never reset or rebase
   the shared branch. If creation fails and `dev` is still missing, stop.
2. Open a non-draft PR with an explicit base, for example
   `gh pr create --base dev --head "$(git branch --show-current)"`.
   Resolve conflicts on the topic branch.
3. Verify the base and wait for required checks and reviews. Use **Create
   a merge commit** and verify the result on `dev`. This completes the change.

Only [stable releases and urgent hotfixes](RELEASING.md#release-workflow)
target `main`. Publishing is a separate manual action.

## Validation

[CI](../.github/workflows/ci.yml) runs on the transition from draft to
**Ready for review**. Opening a non-draft PR, pushing more commits and
merging into `dev` do not trigger a run. For `dev` or `hotfix/*` into `main`,
open a draft PR and mark it ready. If the head changes, convert it back
to draft and mark it ready again. Wait for the check on the new commit.

The [path check](../.github/scripts/ci-changes.sh) compares the full proposed
merge with its base, counting both sides of a rename.

| Changes in the PR | Checks |
| --- | --- |
| Only root Markdown, `docs/`, `LICENSE`, `.gitignore` or the actionlint config | Skip tests and builds |
| Workflows, CI helpers or release-only tooling such as version planning and feed publishing, optionally with docs | Shell syntax and Python tooling tests, including Sparkle signatures |
| App code, resources, tests, Xcode project, build scripts, unknown paths or an unavailable diff | Tooling checks, unsigned Xcode tests, universal store archive and direct build verification |

Run **Actions → CI → Run workflow** for all checks on a chosen branch.
Release validation always tests the tagged code. For local changes, check
documentation links, run `bash .github/scripts/check.sh --tooling-only` for
release scripts and use the unsigned test command below for app changes.
To include the Sparkle signing test, first set
`export SPARKLE_DIR="$PWD/.build/sparkle"` and run
`bash .github/scripts/prepare-sparkle.sh`.

## Run and test

Open [Shooot.xcodeproj](../Shooot.xcodeproj), select **Shooot** and **My Mac**,
then press **⌘R** to run or **⌘U** to test. Grant screen recording access to
**Shooot Debug** separately from the release app.

For an unsigned test run from the repository root, use the same command as
[CI](../.github/scripts/check.sh).

```sh
xcodebuild -project Shooot.xcodeproj -scheme Shooot -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO test
```

## README screenshots

The [feature tour](../README.md#features) starts at `## Features` and ends at
the next level-two heading. Give each feature one `###` heading, one short
paragraph and one Markdown image with descriptive alt text. Keep filenames
stable when changing titles. To reuse the tour, copy [images/](images/)
from the same revision, including `icon.png`, and preserve the paths relative
to the README. Put detailed instructions in the [user guide](USAGE.md).

Run [render.sh](screenshots/render.sh) on a Mac with Xcode 27.1, Metal and
a logged-in desktop session. Pass filenames without the `.png` suffix to
refresh only the examples you changed.

```sh
docs/screenshots/render.sh markup pin
```

Omit the names to regenerate the full set. The `copy-text` example needs a
Mac with Live Text and the ability to recognize the sample email address.
If recognition fails, the script stops before replacing any images. You can
still render other examples by name.

The script builds an unsigned Debug app in `.build/TourDerivedData` for the
icon and version. It compiles the app sources and [renderer](screenshots/Render.swift)
together with a separate entry point so the helper can prepare private view
state offscreen. The helper uses isolated preferences, a simulated login item
and [fictional documents](screenshots/Samples.swift). It supplies the ticket
bounds to Smart Capture and generates a [temporary movie](screenshots/Recording.swift)
for the native trim controls. It never records your desktop, registers global
shortcuts or writes to your clipboard.

[Core Animation and Metal](screenshots/Scene.swift) composite the native views
in light mode over a fixed wallpaper with simulated window shadows. Display
scale, transparency settings and the current build number can affect the result.
The script checks the requested filenames before copying the PNGs. Inspect the
rendered README for readable controls, accurate captions and complete selections.
Check the highlighted ticket edges, selected address, pin controls and trim
strip when refreshing those images.
