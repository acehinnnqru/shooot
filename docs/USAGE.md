# Using Shooot

[Installation and setup](../README.md#getting-started) · [Feature tour](../README.md#features)

## Take a screenshot

Click the viewfinder in the menu bar and choose **Capture Area…**. Drag the
crosshair to select an area and release to capture it. Press **⌘V** to paste
the screenshot or **Esc** during selection to cancel.

The menu also offers these commands.

- **Capture This Display** takes a screenshot of the display under the pointer.
- **Capture All Displays** combines your displays into one image, preserving
  their desktop arrangement.
- **Capture Focused Window** captures the active app’s front document or
  modal dialog without the window shadow.

If Shooot asks for screen recording access, click **Open System Settings**.
Drag the app icon from the permission panel into **Screen & System Audio Recording**
or add it with **+**. Turn on access and click **Quit & Reopen** in Shooot.

## Use Smart Capture

Choose **Smart Capture…** to freeze the screen while you pick a target.
Move near the edge of a window or a detected rectangle. When its outline
lights up, click to capture it. To capture the entire display, click the
display icon in the lower-right corner. Area and display captures use the
frozen frame.

To line up all four sides of an area, press near one corner and drag to the
opposite corner. The starting guides disappear when you press. New guides
appear as the moving edges snap into place. Hold **Option** as you press to
set a free starting point, or hold it while dragging to bypass snapping.

## Edit a screenshot

Click the lower-right thumbnail to open the editor. Hover to pause its
four-second countdown. Pinch to zoom, scroll with two fingers to pan or
press **⌘0** to fit the image to the window.

- **Crop** — Drag around the part to keep. Adjust the corners or move the
  selection, then click **Apply** or press **Return**.
- **Pen**, **Arrow**, **Rectangle** and **Ellipse** — Pick a color and line
  width, then drag. Hold **Shift** to snap arrows to 45° increments or draw
  a square or circle.
- **Text** — Click to type a label. Press **Return** to finish, drag to move
  it or double-click to edit it again.
- **Number** — Choose a color and diameter. Each click adds the next number,
  starting at 1. Drag a marker to reposition it.
- **Mosaic** and **Blur** — Set the block size or blur radius, then drag over
  an area. Hold **Shift** for a square.

Press **⌘Z** to undo or **⇧⌘Z** to redo. With no text selected, click **Copy**
or press **⌘C** to copy the image and close the editor. Choose **Cancel** or
press **⌘W** to discard your edits.

**Esc** first clears a text selection or cancels a pending crop or drag.
Otherwise it closes the editor and copies any edits by default. Turn off
**Settings → After capture → Copy Edits on Esc** to skip that copy.

## Copy text from the screen

Choose **Copy Text from Area…** and drag over the text on the frozen screen.
Shooot copies plain text without saving or previewing an image. Press **Esc**
to cancel. If Shooot finds no text, your clipboard stays unchanged.
Recognition runs on your Mac.

On Macs with Live Text, drag across words in the editor or a pinned screenshot
and press **⌘C** to copy just those words. In the editor, click the active
markup or crop tool again to resume text selection. Press **⌘A** to select
all recognized text, or click empty space to clear the selection.

To copy all recognized text in one step, press **⇧⌘C** in the editor or
right-click a pin and choose **Copy Text**. Both work without Live Text.

## Pin a screenshot

Click **Pin** in the editor to keep the edited image above other windows.
Pinning closes the editor and leaves the clipboard unchanged. Drag a blank
area to move the pin, hold **Option** to drag from text or drag a corner
to resize it.

Hover to reveal the close button and opacity. Click the percentage and drag
the slider to set opacity from 20% to 100%. Release to see the new percentage.
You can also right-click and choose a preset under **Opacity**.

## Record and trim a video

Choose **Record Area** from the menu bar and drag a rectangle to start a
silent recording. **Smart Capture…** offers two more ways to record.

- Press **R**, then drag an area or click a highlighted window. Press **R**
  again before selecting to switch back to screenshots.
- After drawing an area or pressing a highlighted window, keep the mouse
  button down and the pointer still for three seconds. Release sooner to
  take a screenshot.

Both triggers are on by default. In **Settings → Smart Capture**, turn off
either trigger or set **Hold Duration** to 1–10 seconds.

Choose **Stop Recording** in the menu bar. The preview opens in **Clip**
mode. Trim the ends or choose **Cancel** to keep the full recording. Play
the result and use **Clip** to adjust it again. **Show Recording Preview**
brings the most recent open preview to the front.

**Copy** copies the MP4. Open its menu and choose **Copy as GIF** for a
looping animation. If the GIF is too large, trim the clip and try again.
**Save** writes an MP4 to your screenshot folder and asks you to choose one
if needed.

Save or copy the recording before closing the preview, which discards the
temporary file. If you close during export, the preview waits until the
export succeeds. If it fails or you cancel it, the preview stays open
with your trim intact.

## Customize Shooot

Open **Settings…** from the menu bar.

- **Keyboard shortcuts** — All global shortcuts start unassigned.
  Click **Set Shortcut** or an existing shortcut and press a combination
  that includes Control, Option or Command. Click **Cancel** or press **Esc**
  to leave the current shortcut unchanged. To remove a shortcut, click
  **Clear** next to it or press **Delete** while editing it.
- **After capture** — Shooot copies screenshots and shows a **Thumbnail**
  by default. Change the corner, set **Preview** to **Window** to open the
  editor immediately or choose **Off** to skip previews.
- **Automatically Save Screenshots** — Turn this on and choose a folder to
  save original PNGs before editing. Automatic saving is off by default.
  Keep at least one destination enabled (clipboard, preview or folder).
- **General → Launch at Login** — Turn this on to start Shooot when you sign
  in. If macOS asks for approval, click **Open System Settings…** and allow
  Shooot in Login Items.

The [GitHub version](updates.md) checks for stable updates automatically,
downloads them in the background and installs them when you quit. In
**Settings → General**, turn off **Automatically Install Updates on Quit**
to review updates first. **Check for Updates…** remains available in the
menu bar and Settings even with automatic checks off.
