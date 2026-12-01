# Shooot · First release

**Design proposal for macOS 14 and later**

Press **⌃⇧4**, drag across part of the screen, then paste. The image is already on the clipboard. A thumbnail appears briefly in the lower-right corner. Click it to take a closer look, or keep working and let it disappear. Saving to disk is opt-in.

## Menu bar

Launch straight into the menu bar with a monochrome viewfinder icon. Use the native macOS status menu for its standard keyboard navigation. It contains four capture commands, then a single separator above **Settings…** and **Quit Shooot**. Each capture command shows its assigned shortcut on the right. There is no launcher window or Dock icon.

| Menu command | What gets captured |
| --- | --- |
| **Capture Area…** | Drag a rectangle on one display and release to capture. Before dragging, press Space to switch to window selection. Hover highlights the target, including an inactive window. Click to capture it, or press Space again to return to the crosshair. Esc cancels without changing the clipboard or creating a file. |
| **Capture This Display** | The entire display containing the pointer when the command is invoked. Choosing the command from a menu bar on a second display captures that display. |
| **Capture All Displays** | One PNG arranged like the displays in macOS Display settings. Preserve offsets, leave gaps transparent, and include a mirrored display only once. With one display, the result matches Capture This Display. |
| **Capture Focused Window** | The window that had keyboard focus immediately before the shortcut or menu interaction. The pointer can be on a different display. If the window disappears or no eligible window has focus, show brief feedback and end the capture. |

Quick Capture is the global shortcut for **Capture Area…**. Give it **⌃⇧4** by default. Leave the other three shortcuts unassigned until the user chooses them. Menu commands work even with every shortcut cleared. Exclude the pointer, Shooot windows, the open menu, selection overlays and thumbnails from the image.

## Settings

Follow the single scrolling column in Pasket’s `ShortcutSettingsView.swift`. A draggable header holds a leading symbol, a 16 pt title, and a single close button on the right. Stack **Keyboard shortcuts** above **After capture** so users can see the capture commands and what happens next in the same panel. Changes apply immediately.

Use the classic HUD material from `PasketSurface` in `ContentView.swift` for the macOS 14 design. Give the panel a continuous 20 pt corner radius. Shooot omits the ornamental outer stroke. Inset the content 18 pt horizontally and 16 pt vertically. Separate groups with 24 pt of space. Group rows on a faint 3.5% primary-color fill with 10 pt corners and 12 pt row padding. Use 12 pt section headings, 13 pt medium row titles, and 11 pt secondary text only where it explains a choice.

**Keyboard shortcuts** has four rows in menu order. Use a leading symbol for each command. At the right, display each assigned key in its own 22 pt-high monospaced keycap, spaced 4 pt apart, or show **+ Set Shortcut**. Buttons sit on a clear background at rest and gain a subtle fill on hover or press. Keep a visible keyboard focus ring. Click to record, press Delete to clear, or press Esc to cancel editing. If the new binding is duplicated or cannot be registered, keep the previous working binding and explain the conflict in that row. The area selector shows the hint **Drag to capture · Space for window · Esc to cancel**.

**After capture** uses the same left-aligned labels and trailing controls.

| Setting | Proposed default | Behavior |
| --- | --- | --- |
| Copy to Clipboard | On | Copy the finished image once. It can be pasted immediately, including while the thumbnail is visible. |
| Preview | Thumbnail · Bottom Right | Choose Off, Thumbnail or Window. Show the corner picker only for Thumbnail. Each of the four corners is available. |
| Save to Folder | Off · No folder selected | The switch controls automatic writes. A separate folder control is always available. Choosing a folder while saving is off leaves saving off. Turning saving off remembers the folder. |

When saving is enabled for the first time without a destination, open the system folder picker. Cancel leaves the switch off. When enabled, write one uniquely named PNG per successful capture without a save dialog. Keep at least one destination active. If the user turns off the last one, keep it active and explain why next to the control.

## Preview

A thumbnail shows only the image. Borrow the 14 pt continuous corner and soft shadow from `PasketToastView.swift`. Leave the pixels inside the rounded preview untinted. Place it 16 pt inside the chosen corner of the captured display’s usable area. For all-display captures, use the display that held the pointer at invocation. The thumbnail leaves keyboard focus where it was. It disappears after four seconds, pauses on hover, and is replaced by the next capture.

Clicking the thumbnail opens the same image in a resizable preview window. The **Window** preference opens this view immediately. Fit the image within the visible screen, retain its aspect ratio, and use native window controls. **⌘C** copies the image and **Esc** closes the preview. Closing or dismissing either preview leaves completed clipboard and file actions intact.

## Implementation and review

The current prototype captures the main display with ScreenCaptureKit and asks where to save each PNG. Keep its macOS 14 baseline, native-resolution single-display capture, and exclusion of Shooot and the pointer.

1. **Menu bar and settings.** Replace the launch window with the status item and settings scene. Route menu commands and global shortcuts through the same four capture commands. Store shortcut bindings, output preferences, and the folder selection separately.
2. **Capture targets.** Resolve the pointer display and foreground window before presenting Shooot UI. Verify true focus using two windows from the same app, with the pointer over the inactive one. If exact focus needs an additional system permission, request it only when this command is used. For all displays, map the logical desktop onto a single canvas at the highest participating scale, resampling lower-density displays to preserve their relative size.
3. **Outputs.** Feed one immutable capture result to the enabled actions. Retain sandbox access to the chosen folder across relaunches. If writing fails, keep the image available and offer **Choose Folder and Retry**. A file error must not undo a successful copy or preview. Explain missing Screen Recording access on first use and provide a route to System Settings.

For acceptance, capture from a second display using both the menu and a shortcut. Verify that a window can be picked without focusing it, that the focused-window command still targets the original app when invoked from the menu, and that a second capture excludes the previous thumbnail. With automatic saving off, complete the capture-and-paste flow without a file or save dialog. With it on, repeat after relaunch and check that exactly one PNG lands in the selected folder.
