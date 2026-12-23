# Usage guide

[简体中文](usage.md) · [English](usage.en.md)

See the [installation guide](install.en.md) for setup and updates, and the [release notes](release-notes.en.md) for version changes.

## Resizing a capture region

- For screenshots, scrolling captures, text extraction, and recording, drag anywhere along any edge or use a corner to resize the region. You do not need to target an edge midpoint.
- Hovering over an edge shows its resize cursor. You can still move the region or edit annotations inside it.

## Patch pages during screenshots

- More Settings → General → Hide Patch pages during capture offers Automatically hide, Keep visible, and Ask every time. Automatically hide is the default, including after upgrading.
- This covers screenshots, subject captures, scrolling captures, and screen text extraction. Open settings, clipboard history, and text-result pages are temporarily hidden and return when capture finishes or is canceled. They stay hidden throughout a scrolling capture and return when that entire session ends.
- Ask every time prompts only when pages are visible. Choose Hide and Capture, Keep Visible and Capture, or Cancel. Page content is preserved; previously hidden or closed pages are not reopened.
- Desktop pins still follow their own screenshot setting. Recording settings are independent.

## Scrolling captures

- Hover to identify a window and click to select it, or drag a region. Press `R` for free selection or `W` for window selection.
- Start a scrolling capture from the regular screenshot toolbar to capture the same region again. Existing annotations require confirmation before clearing; canceling keeps the original screenshot.
- Scroll automatically or manually. You can finish, save, pin, extract text, or annotate at any time. Unmatched frames are skipped; automatic mode switches to manual so you can continue scrolling or export the existing result.
- Drag the six-dot handle on the left to move the toolbar, status, and preview together. Dragging stops automatic scrolling and keeps the stitched image so you can continue scrolling manually. Double-click the handle to restore automatic panel placement.
- Confirming Reselect starts a new capture. Press Esc to keep the previous result and return to the paused state.
- Captures retain the original pixels and support lossless PNG export. Dynamic layouts or multiple scrollable areas may not stitch reliably; fixed headers and overlays may remain or repeat. At the memory budget or height limit, save the current result before starting another segment.

## Desktop pins

- Place the insertion point in the destination app, hover over a text or image pin, then click Copy and Paste. The destination must accept the content type. If Accessibility permission is missing, the content is copied and you can press ⌘V in the destination.
- Pin images or editable text to the desktop, including other apps' full-screen Spaces. New pins appear near the pointer. Hover over the exposed part of an overlapping pin to bring it and its toolbar forward. Moving away restores the previous order. Click the pin to keep it in front.
- Images keep their aspect ratio. Large images initially fit within half the available screen width and height. Zoom with two-finger scrolling, the mouse wheel, or pinch gestures, then drag the whole image to view it. Copy, save, and text recognition use the original pixels.
- Text pins fit their content width. Long text wraps and expands fully without internal scrollbars, initially staying within half the available screen width and height. Zooming preserves styles and line breaks. Drag enlarged text to view it; while editing, use the toolbar's move handle or Option-drag.
- Double-click a text pin or choose Edit Text, then select text to adjust color, font size, bold, or italic, with undo support. Click outside the pin and its toolbar to keep your edits and exit editing. Finishing copies all text and styles; a separate Copy action prioritizes the selection. While editing, ❌ or Esc leaves editing and keeps the pin and its current text without copying. Outside editing, ❌ closes the pin.
- Finishing image annotations automatically copies the result. New annotations are not automatically selected: style changes affect future annotations unless you explicitly select an existing one.
- Click an image pin to activate Patch before pinching. After switching to another app, click the pin again. Scroll-wheel zoom works directly.
- Pinning new content does not restore hidden pins. Show All Pins restores only the most recently hidden group at its previous positions.
- Deleting or clearing history does not close existing pins. Quitting Patch closes all pins.
- On the home screen, open More Settings → General for the separate Hide desktop pins in screenshots and Hide desktop pins in recordings switches. Both default to on and are saved automatically. Turn off screenshot hiding to include visible image and text pins in regular and scrolling captures; manually hidden pins stay hidden, and operation overlays remain excluded.

## Annotations

- Click the pen tip icon to open Annotate. Select the paintbrush icon (Brush) to draw freehand.
- In region, window, full-screen and subject captures, drag the six dots at the left of the floating toolbar to move just the toolbar. Double-click the handle to restore automatic placement. Each new capture starts with automatic placement.
- When you annotate an image pin, a clipboard history image, or a scrolling capture, the workspace opens in the center of the current display. Drag the four-way arrow or an empty area of the top bar to move the entire window. For an existing desktop pin, Finish updates the pin and Cancel keeps the original image. Both return the pin to its previous position.
- Drag any window edge or corner to resize the workspace. The toolbar reflows while the image keeps its current zoom.
- Text annotations stay on one line when there is enough space to the right. Press Enter for a new line; click elsewhere on the canvas or finish the annotation to commit the text.

## Clipboard history

- Patch reads the current clipboard at startup and automatically collects images, plain and basic rich text, video files copied in Finder, and recordings saved through Patch while running. Collection has no toggle and cannot detect all sensitive content.
- History stays only in process memory, is not written to disk, and is cleared on quit. Closing the home window leaves Patch running and collecting in the menu bar; choose Quit from the Patch menu to exit.
- Text color, size, bold, and italic survive history previews, copying, and repinning. Changes to text or styles create a new entry; identical content and styles remain deduplicated.
- Filter by images, text, or videos. Click a text or image card to pin it, or a video card to open it in the default app. Each record has separate Copy and Delete actions with hover descriptions. To paste text into another app, click Copy, return to the desired input, and press ⌘V. Copying preserves plain text and available basic rich text. The receiving app decides which styles it supports.
- Click Annotate on an image card to open the workspace. Cancel closes it without creating a pin. Finish copies and pins the annotated image and keeps the original record. Copy and Save leave the workspace open without creating a pin.
- Click the up arrow on a card to pin it to the top of history. You can pin up to 4 items across all categories. The most recently pinned item appears first. Click the green arrow again to return the item to its original date group.
- Clear removes unpinned items in the selected category. In All, it removes unpinned items across all categories. You can delete a pinned item individually. Quitting Patch clears every item.
- Batch pinning to the desktop uses images and text in their original capture order, newest first, regardless of filters or pins in history. The default is 5 items, adjustable from 1 to 20 in More Settings.
- Video records retain only file references and thumbnails. Deleting a record does not delete the video. Copy the file again if it has been moved, deleted, or become inaccessible.
- History holds up to 30 text clips, 20 images, and 5 videos, including pinned items. At the item or memory limit, Patch removes the oldest unpinned items in that category. If pinned items leave too little space, Patch keeps the existing items and warns that the new item was skipped. See the [privacy notice](privacy-policy.en.md) for limits and data handling.

## Screen recording

- Recording begins after the save location and permissions are confirmed, followed by a three-second countdown. System audio and microphone input can be enabled separately.
- Pause and resume are supported. Paused time is excluded, and the result is saved as one MP4.
- Hiding the control window keeps recording; use Show Controls in the menu to restore it. Closing the control window stops and saves the recording.
- Pause, resume, or stop from the Patch menu, or stop with macOS's menu bar recording control. The control window, region border, and outer mask are excluded from the video.
- Turn off More Settings → General → Hide desktop pins in recordings to include visible pins, including image and text pins added during recording. Other Patch feature windows remain excluded. The preference applies to the next recording and stays fixed across pause and resume; it does not control other recording apps.
- If saving fails, recording segments are retained and the control window reappears so you can retry.

## Stickers and settings

- Drag stickers in the More panel to reorder them. The order is saved across launches; the toolbar shows the first designs that fit.
- Appearance can follow the system or use light or dark mode. Your choice is saved.
- The interface supports Simplified Chinese and English and follows the system by default; other system languages use English. Language changes in More Settings take effect after restarting. Original screenshots and clipboard content are not translated.

## Permissions and quitting

- Screen, microphone, and accessibility / device control permissions are requested as needed. Restart Patch if a granted permission has not taken effect.
- Closing the home window leaves Patch running in the menu bar. Choose Quit to end the app and clear the session's history and pins.
- The Dock icon remains while feature windows are open or minimized. Closing all of them returns Patch to menu-bar-only operation.
