# Patch 0.1.7

[简体中文](release-notes.md) · [English](release-notes.en.md)

- Keep up to four items at the top of clipboard history, with the most recently pinned first. Clear keeps them until you quit. Text history now holds up to 30 items, and switching categories is smoother.
- Annotate images directly from clipboard history. Cancel closes the workspace. Finish copies the result and pins it to the desktop, keeping the original record.
- Use Copy and Paste on desktop pins. Hovering over overlapping pins is more stable, and moving away restores the previous order.
- Annotation workspaces open centered on the current display. Drag the header to move them. Exports add padding where annotations extend past the image. Drag the six-dot handle to move screenshot and scrolling capture toolbars, or double-click to restore automatic placement.
- Reduced delays when starting a capture and stitching manually scrolled content. Scrolling captures show the selection sooner and exclude the border and toolbar from the first frame.
- Smaller app and installers, with the same vector sticker quality.

Requires a Mac with Apple silicon and macOS 15 or later. Save important pins and clipboard records before quitting the old version and replacing Patch.app. The app is ad-hoc signed and has not been notarized by Apple. [Installation guide](install.en.md)

## Patch 0.1.6

- Starting a screenshot from the main window now opens the selection on the current desktop when Patch automatically hides its window, avoiding a jump to another full-screen app.
- Click anywhere on an image card in clipboard history to pin the original image, including transparent pixels and the checkerboard margins around the thumbnail.
- Copy and Delete now work on the first click, even when the button’s hover tip is visible.

Requires a Mac with Apple silicon and macOS 15 or later. Save important pins and clipboard records before quitting the old version and replacing Patch.app. The app is ad-hoc signed and has not been notarized by Apple. [Installation guide](install.en.md)

## Patch 0.1.5

This update improves capture selection, annotation workspaces, and settings:

- Added “Hide Patch pages during capture” with Automatically hide, Keep visible, and Ask every time. Pages hide automatically by default and return when capture finishes or is cancelled.
- Resize capture selections anywhere along their four edges, with directional resize cursors on hover.
- Resize scrolling-capture and image-pin annotation windows from any edge or corner. The toolbar reflows while the image keeps its current zoom.
- Text annotations avoid early wrapping when space is available and support Enter for a new line. Cancel in text-pin editing returns to the pin while retaining the pin and its current text.
- Added hover descriptions for clipboard history actions, including Copy, Delete, Pin, and Clear.
- Unified annotation workspace backgrounds and borders, refined settings switches and permission alert layout, and simplified the capture-page hiding prompt.

Requires Apple Silicon and macOS 15+. Save any pins you want to keep before quitting the old version, then replace Patch.app in its existing installation location. The app remains ad-hoc signed and is not notarized by Apple. Permissions may need to be granted again. See the [installation guide](install.en.md).

## Patch 0.1.4

This update improves capture area selection and simplifies subject capture:

- Screenshots, text extraction, and recording preview the current screen when no window is under the pointer. Click to select it or drag to choose an area. Windows take priority when the pointer moves over them.
- Text extraction now offers area, window, and full-screen selection controls.
- Drag inside a full-screen selection to choose a new area when no annotation tool is active. The interior uses a crosshair cursor; single clicks and very small drags preserve the selection.
- The dedicated subject capture entry hides other capture modes and their shortcuts. Subject mode hides text extraction and scrolling capture while retaining subject selection, annotations, save, pin, and finish actions.
- Scrolling capture explicitly asks you to select scrollable content when no window is detected.

Requires Apple Silicon and macOS 15+. Save any pins you want to keep before quitting the old version, then replace Patch.app in its existing installation location. The app remains ad-hoc signed and is not notarized by Apple. Permissions may need to be granted again. See the [installation guide](install.en.md).

## Patch 0.1.3

This update improves annotation, text pin editing, and clipboard history:

- Finishing image annotations or text pin editing automatically copies the complete result before returning to the normal pin state.
- After placing a new annotation, changing its sticker, color, or other style sets the next annotation's defaults. Explicitly select an existing annotation to edit it.
- Edit Text supports color, font size, bold, italic, and undo for selected text. Chinese italic text now visibly slants. Text annotations on images retain color and font size controls.
- Copying, repinning, and clipboard history preserve basic text styles. Valid RTF from other apps can also become editable text pins. Style changes create a new history entry; identical content and styles remain deduplicated.
- Default text colors no longer become fixed white when copied. Explicit colors remain unchanged.
- Fixed zooming out on text pins. Short text fits its content; long text wraps and expands fully without internal scrollbars. Initial width and height each stay within half the available screen area; zoom and drag the whole pin to inspect it.

Requires Apple Silicon and macOS 15+. Save any pins you want to keep before quitting the old version, then replace Patch.app in its existing installation location. The app remains ad-hoc signed and is not notarized by Apple. Permissions may need to be granted again. See the [installation guide](install.en.md).

## Patch 0.1.2

This update adds pin capture preferences and fixes a background alert that could make the app appear unresponsive:

- General settings now has separate “Hide desktop pins in screenshots” and “Hide desktop pins in recordings” switches. Both default to on and are saved automatically.
- Turn off screenshot hiding to include visible image and text pins in regular and scrolling captures. Manually hidden pins stay hidden, and operation overlays remain excluded.
- Turn off recording hiding to include desktop pins, including pins added during recording. Recording controls, the region guide, and other app windows remain excluded. The preference applies to the next recording and stays fixed across pause and resume.
- Error alerts triggered while the app is in the background now activate and receive focus before blocking further actions. Dismiss the alert to continue.

Requires Apple Silicon and macOS 15+. Save any pins you want to keep before quitting the old version, then replace Patch.app in its existing installation location. The app remains ad-hoc signed and is not notarized by Apple. Permissions may need to be granted again. See the [installation guide](install.en.md).

## Validation status addendum

This updates the current validation status without rewriting the results recorded at release time:

- The v0.1.2 release records passing synthetic capture pixels, recording lifecycle, background alert focus, and focused bilingual settings checks. Follow-up menu-bar hover checks did not reproduce menu movement or clipping, but the original automated check still intermittently fails to complete its observations. The cause remains under investigation; this is not a claim that a product defect has been fixed.
- Extended real recording and in-place upgrades from older versions still need testing on a real system. These are unverified, not known test failures. See the maintainer's [release checklist (Chinese)](release-checklist.md).

## Patch 0.1.1

This update improves scrolling capture capacity and explains what to do when a limit is reached:

- Original pixels are preserved without reducing resolution. PNG export remains lossless.
- The stitching budget scales with physical memory, increasing its maximum from 128 MiB to 512 MiB. The height limit increases from 20,000 to 60,000 pixels. Actual capacity still depends on selection width and the memory budget.
- Separate messages explain memory, height, and oversized-region limits. At a limit, stitching stops, Continue is hidden, and automatic scrolling is disabled. Save or finish the current segment, then start a new capture from the remaining page content.
- Existing results remain available to save, pin, extract text, or annotate. Cancelling reselection or saving preserves the correct limit message.

Requires Apple Silicon and macOS 15+. Quit the old version and replace Patch.app in its existing installation location. Preferences are retained; permissions may need to be granted again. The app remains ad-hoc signed and is not notarized by Apple. See the [installation guide](install.en.md).

## Patch 0.1.0

This first stable release includes the following changes since Preview 5:

- Save, pin, or extract text directly from a scrolling capture. Annotated scrolling captures can also be pinned or used for text extraction.
- Start a scrolling capture from the regular screenshot toolbar. Scrolling selection recognizes windows by default and also supports dragging a region.
- Improved trackpad zoom interaction for image pins: click an image pin before pinching; scroll-wheel zoom continues to work directly.
- Consistent background lighting across the home screen, settings, clipboard history, recording, and text result windows.
- Updated DMG layout with drag-and-drop installation from Patch to Applications.
- Chinese and English README, release notes, installation guide, usage guide, and privacy notice.

Requires Apple Silicon and macOS 15+. DMG and ZIP installers are provided. The stable release label does not change its signing status: the app is ad-hoc signed, without a Developer ID signature or Apple notarization. See the [installation guide](install.en.md) for first-launch prompts and permissions.

Clipboard history and pins are cleared on quit. Scrolling captures may not stitch reliably with dynamic layouts or multiple scrollable areas. Historical changes are listed in the [Preview 5 release notes (Chinese)](preview-5-release-notes.md).
