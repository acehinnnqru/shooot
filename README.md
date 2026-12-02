# Shooot

Shooot is a macOS menu bar screenshot app. Press **⌃⇧4** and drag to capture an area, then paste the image with **⌘V**. Press **Space** before dragging to pick a window, or **Esc** to cancel.

## Run

Open `Shooot.xcodeproj` in Xcode, select the **Shooot** scheme and **My Mac**, then press **⌘R**. The app requires macOS 14 or later.

Click the viewfinder in the menu bar to capture an area, the display under the pointer, all displays, or the focused window. All-display captures preserve the desktop arrangement in one image. The focused-window command captures the active app’s front document or modal dialog. If a floating palette has keyboard focus, use Space in area capture to pick it directly.

On first capture, allow the running build in **System Settings → Privacy & Security → Screen & System Audio Recording**, then quit and reopen it. Xcode runs **Shooot Debug** (`com.acehinnnqru.Shooot.Debug`). The release build is **Shooot** (`com.acehinnnqru.Shooot`). Each has its own permission and preferences.

## Settings

Open **Settings…** from the menu bar to assign a global shortcut to each capture mode. Click a shortcut and press its replacement, or press Delete to clear it.

By default, a capture goes to the clipboard and appears as a thumbnail in the lower-right corner. Click the thumbnail to open the image. Settings lets you change the corner, open a preview window immediately, or turn previews off.

**Save to Folder** starts off. Choose a folder and enable the switch to save PNG files automatically. Turning the switch off preserves the destination for next time.
