# Developing Shooot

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
