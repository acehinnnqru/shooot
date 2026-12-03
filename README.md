# Shooot

Shooot is a macOS menu bar screenshot app. Press **⌃⇧4** and drag to capture an area, then paste the image with **⌘V**. Press **Space** before dragging to pick a window, or **Esc** to cancel.

## Run

Open `Shooot.xcodeproj` in Xcode, select the **Shooot** scheme and **My Mac**, then press **⌘R**. The app requires macOS 14 or later.

Click the viewfinder in the menu bar to capture an area, the display under the pointer, all displays, or the focused window. All-display captures preserve the desktop arrangement in one image. The focused-window command captures the active app’s front document or modal dialog. If a floating palette has keyboard focus, use Space in area capture to pick it directly.

On first capture, follow macOS’s screen recording prompt. When access is missing, Shooot opens **System Settings → Privacy & Security → Screen & System Audio Recording** and shows a draggable app icon. Drop the icon in the list or add the app with **+**, then turn on access and reopen Shooot if prompted. Xcode runs **Shooot Debug** (`com.acehinnnqru.Shooot.Debug`). The release build is **Shooot** (`com.acehinnnqru.Shooot`). Each has its own permission and preferences.

## Settings

Open **Settings…** from the menu bar to assign a global shortcut to each capture mode. Click a shortcut and press its replacement, or press Delete to clear it.

By default, a capture goes to the clipboard and appears as a thumbnail in the lower-right corner. Click the thumbnail to open the screenshot editor. Settings lets you change the corner, open the editor immediately, or turn previews off.

Crop the screenshot or mark it up with the pen, shape, and text tools. Pinch to zoom and scroll with two fingers to pan. **Copy** copies the result and closes the editor. **Esc** does the same when you have edits, unless you turn off **Copy Edits on Esc** in Settings. **Cancel** closes the editor and discards the edits.

**Pin** opens the result as a floating image. Drag the image to move it or drag a corner to resize. Hover to reveal the close button and the current opacity. Click the percentage to turn it into a slider. Release the slider to return to the updated percentage, or use the right-click menu to set opacity.

**Save to Folder** starts off. Choose a folder and enable the switch to save PNG files automatically. Turning the switch off preserves the destination for next time.
