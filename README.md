<p align="center">
  <img src="docs/images/icon.png" width="96" alt="Shooot app icon">
</p>

<h1 align="center">Shooot</h1>

<p align="center">Press ⌃⇧4, drag, then paste with ⌘V.</p>

<p align="center">A macOS menu bar app for screenshots and silent screen recordings.<br>
Mark up a capture, copy text from it or share a short clip.</p>

<p align="center">
  <a href="https://github.com/acehinnnqru/shooot/releases">Download for macOS</a> ·
  <a href="#features">Features</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="docs/USAGE.md">User guide</a>
</p>

## Features

### Capture a window or just the part you need

Choose **Smart Capture…** to freeze the screen. Move the pointer near the edge
of a window or a rectangle, like a ticket on a booking page. Click when it
lights up, or drag to select an area. Guides snap to nearby edges. Hold
**Option** to place the selection freely.

![Smart Capture highlighting a train ticket with guides along its right and bottom edges](docs/images/smart-capture.png)

### Mark up a screenshot

Click the thumbnail to crop a screenshot or draw on it. Use **Number** to
mark the departure time and platform, add an arrow pointing to the seat,
then drag **Mosaic** or **Blur** over the booking code. Click **Copy** and
paste the edited image into a message.

![Shooot’s editor with numbered departure and platform details, an arrow pointing to the seat and a pixelated booking code](docs/images/markup.png)

### Copy text without retyping it

Choose **Copy Text from Area…** and drag over an address to copy it as plain
text. On Macs with Live Text, you can also select individual words in the
editor or a pinned screenshot and press **⌘C**. Recognition runs on your Mac.

![An email address selected in a screenshot with the Copy Text button active](docs/images/copy-text.png)

### Keep a reference in view

Click **Pin** in the editor to keep a ticket above your trip notes. Drag a
corner to resize it, or hover and click the percentage to adjust opacity.
Pinning leaves your clipboard unchanged.

![A ticket pinned over trip notes with the opacity set to 90% and the close button visible](docs/images/pin.png)

### Record and trim a clip

Choose **Record Area** and drag to start a silent recording. In **Smart Capture…**,
press **R** to record an area or a window. Choose **Stop Recording** in the
menu bar, trim the clip, then copy or save an MP4. For a looping GIF, open
the **Copy** menu and choose **Copy as GIF**.

![Recording Preview with yellow trim handles around a clip of a sailboat crossing the bay](docs/images/recording.png)

### Set shortcuts for the captures you use most

Press **⌃⇧4** to capture an area. In **Settings → Keyboard shortcuts**, assign
keys to capture the focused window, the display under the pointer or all
displays at once. **Capture All Displays** keeps the desktop arrangement in
one image.

![Shooot Settings showing the six capture commands and the default Control-Shift-4 shortcut for Capture Area](docs/images/shortcuts.png)

### Choose what happens after capture

By default, Shooot copies the screenshot and shows a thumbnail in the
bottom-right corner. Change the corner, open the editor immediately or turn
previews off. Enable **Automatically Save Screenshots** to keep the original
PNGs in a folder you choose.

![Smart Capture settings with a three-second hold and After capture settings with clipboard copying and thumbnails enabled](docs/images/after-capture.png)

## Getting started

Requires **macOS 26 or later** on Apple silicon or Intel.

1. Download the DMG or ZIP from [GitHub Releases](https://github.com/acehinnnqru/shooot/releases)
   and move **Shooot.app** to **Applications**.
2. Open Shooot and press **⌃⇧4** (Control-Shift-4) or choose **Capture Area…**
   from the viewfinder in the menu bar.
3. If prompted, click **Open System Settings**. Add Shooot under
   **Screen & System Audio Recording**, turn on access and click **Quit & Reopen**
   in Shooot. Press **⌃⇧4** again.
4. Drag over an area and release to capture it. Paste with **⌘V** or click the
   thumbnail to edit. Press **Esc** during selection to cancel.

The [user guide](docs/USAGE.md) covers snapping, markup tools, text selection,
recording gestures, exports and settings.

### Updates for GitHub downloads

Shooot checks for stable releases automatically and installs updates when
you quit. Choose **Check for Updates…** from the menu bar to check manually.
TestFlight manages updates for TestFlight builds.

## Development

Open [Shooot.xcodeproj](Shooot.xcodeproj) in Xcode, select the **Shooot**
scheme and **My Mac**, then press **⌘R**. **Shooot Debug**
(`com.acehinnnqru.Shooot.Debug`) and **Shooot** (`com.acehinnnqru.Shooot`)
have separate permissions and preferences.

See the [screenshot guide](docs/DEVELOPMENT.md#readme-screenshots) to refresh
the feature tour. The [release guide](docs/RELEASING.md) covers signing,
GitHub downloads and TestFlight. See [updates](docs/updates.md) for Sparkle
configuration and testing.

## License

[MIT](LICENSE)

<sub>Screenshots show Shooot in light mode with fictional trip details and a sample wallpaper.</sub>
