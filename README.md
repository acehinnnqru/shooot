# Shooot

Shooot is a macOS menu bar app for screenshots and area recordings. Press **⌃⇧4** and drag to capture an area, then paste the image with **⌘V**. Press **Esc** to cancel.

## Run

Open `Shooot.xcodeproj` in Xcode, select the **Shooot** scheme and **My Mac**, then press **⌘R**. The app requires macOS 26 or later.

Click the viewfinder in the menu bar to capture an area, the display under the pointer, all displays, or the focused window. All-display captures preserve the desktop arrangement in one image. The focused-window command captures the active app’s front document or modal dialog.

Choose **Smart Capture…** to freeze the display while picking a target. Move near a window border or a detected rectangle to see its edge light up, then click to capture it. Click the display icon in the lower-right corner to capture that display, drag to select an area, or press **Esc** to cancel. Region and display captures use the frozen frame.

In Smart Capture, press near one corner and drag to the opposite corner to snap all four edges. Hover guides disappear when you press and lock the starting point. As you drag, guides appear along the moving edges when they snap. Hold **Option** while dragging to place the selection freely, or hold it as you press to set a free starting point.

When screen recording access is missing, Shooot shows a permission panel. Click **Open System Settings**, then drag the app icon into **Screen & System Audio Recording** or add the app with **+**. Turn on access and click **Quit & Reopen** in the panel. Xcode runs **Shooot Debug** (`com.acehinnnqru.Shooot.Debug`). The release build is **Shooot** (`com.acehinnnqru.Shooot`). Each has its own permission and preferences.

## Record an area

Choose **Record Area** in the menu bar and drag a rectangle to start a silent recording. Choose **Stop Recording** to open the preview in **Clip** mode. Trim the video or choose **Cancel** to keep its full length, then play, copy, or save it. Use **Show Recording Preview** to bring an open preview forward again.

In **Smart Capture…**, keep the mouse button down and still after drawing a region or pressing a highlighted window to begin recording. The default hold is three seconds. Press **R** on the overlay to enter recording mode, then drag a region or click a highlighted window. The **Smart Capture** settings let you turn off either trigger or adjust the hold duration.

**Copy** copies the MP4. Open its menu to **Copy as GIF**. **Save** writes an MP4 to the same folder as screenshots and asks you to choose a folder the first time if needed.

If you close the preview while saving or copying, it waits for the export to finish before closing. If the export fails or you cancel, the preview stays open with your trim intact so you can try again.

## Settings

Open **Settings…** from the menu bar to assign a global shortcut to each capture mode. Click a shortcut and press its replacement, or press Delete to clear it.

By default, a capture goes to the clipboard and appears as a thumbnail in the lower-right corner. Click the thumbnail to open the screenshot editor. Settings lets you change the corner, open the editor immediately, or turn previews off.

**Automatically Save Screenshots** starts off. Choose a folder and enable the switch to save original captures as PNG files. The same folder is used when you save a recording from its preview.

## Edit a screenshot

Pinch to zoom and scroll with two fingers to pan. Crop the screenshot, draw with the pen, add shapes or text, or choose one of these tools.

- **Mosaic** and **Blur** apply to a rectangle. Set the block size or blur radius, then drag over the area. Hold **Shift** to select a square.
- **Arrow** points from where you press to where you release. Hold **Shift** to snap to 45° increments.
- **Number** places a circle at each click, starting at 1. Choose a color and diameter, then click to place the next number. Drag an existing number to move it.

Press **⌘Z** to undo or **⇧⌘Z** to redo. **Copy** copies the result and closes the editor. **Esc** does the same when you have edits, unless you turn off **Copy Edits on Esc** in Settings. **Cancel** closes the editor and discards the edits.

**Pin** opens the result as a floating image. Drag the image to move it or drag a corner to resize. Hover to reveal the close button and the current opacity. Click the percentage to turn it into a slider. Release the slider to return to the updated percentage, or use the right-click menu to set opacity.
