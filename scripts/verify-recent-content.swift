// Synthetic content and an isolated pasteboard only; no clipboard history is persisted.
import AppKit
import Darwin

private struct Failure: Error { let message: String }
@MainActor private final class HistoryTestHotKeys: HotKeyBackend {
    func installHandler(_ callback: @escaping (UInt32) -> Void) -> Int32 { 0 }
    func register(_ shortcut: KeyboardShortcut, eventID: UInt32) -> Result<HotKeyToken, HotKeyBackendError> { .success(HotKeyToken(rawValue: UInt64(eventID))) }
    func unregister(_ token: HotKeyToken) -> Int32 { 0 }
    func symbolicShortcuts() -> Result<Set<KeyboardShortcut>, HotKeyBackendError> { .success([]) }
}

@main private struct VerifyRecentContent {
    @MainActor static func main() {
        // macOS's crash dialog can relaunch this command-line probe without its output
        // argument. Exit before creating any windows instead of crashing a second time.
        guard CommandLine.arguments.count == 2 || (CommandLine.arguments.count == 3 && ["--rich-text", "--text-actions", "--image-actions"].contains(CommandLine.arguments[2])) else {
            fputs("This is a command-line test. Run scripts/verify-recent-content.sh from Terminal.\n", stderr)
            return
        }
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }
    @MainActor private static func run() throws {
        _ = NSApplication.shared
        AppLocalization.language = .simplifiedChinese
        if CommandLine.arguments.contains("--image-actions") {
            try imageCardClicks()
            return
        }
        if CommandLine.arguments.contains("--text-actions") {
            try filteringAndScrollers()
            try textHistoryActions()
            print("PASS: text history actions verification completed")
            return
        }
        if CommandLine.arguments.contains("--rich-text") {
            try richTextHistory()
            try retention()
            try clipboard()
            try textHistoryActions()
            print("PASS: rich history, retention and clipboard regression suite")
            return
        }
        try preferences()
        try retention()
        try richTextHistory()
        try dates()
        try clipboard()
        try themesAndWindows()
        try englishHistory()
        try pinnedHistory()
        try filteringAndScrollers()
        try textHistoryActions()
        try imageCardClicks()
        print("PASS: recent content, clipboard lifecycle, preference migration and appearance verification completed")
    }
    @MainActor private static func click(_ control: NSControl, at point: CGPoint) throws {
        guard let window = control.window, let content = window.contentView else { throw Failure(message: "Missing control window") }
        let location = control.convert(point, to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let down = event(.leftMouseDown)
        try require(content.hitTest(control.convert(point, to: content.superview)) === control,
                    "Another view intercepted \(control.action.debugDescription) at \(point)")
        try require(control.cell!.hitTest(for: down, in: control.bounds, of: control).contains(.trackableArea),
                    "Control cell did not accept \(control.action.debugDescription) at \(point)")
        // Dequeue both events so AppKit's popover dismissal gets the same first click as the control.
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        NSApp.postEvent(down, atStart: true)
        while let next = NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseUp], until: Date(), inMode: .default, dequeue: true) {
            NSApp.sendEvent(next)
        }
    }

    @MainActor private static func imageCardClicks() throws {
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let store = RecentContentStore()
        // The left quarter of this portrait image is transparent, even inside its fitted frame.
        store.addImage(fixture().cropping(to: CGRect(x: 0, y: 0, width: 80, height: 240))!, pixelScale: 1)
        let id = store.items[0].id
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var pins: [UUID] = [], edits: [UUID] = [], copies = 0
        let history = RecentContentWindowController(store: store, pasteboard: board,
            onCopy: { copies += 1 }, onEditImage: { edits.append($0.id) }, onPin: { pins.append($0.id) })
        defer { history.close() }
        history.showWindow(nil)
        let window = history.window!, content = window.contentView!
        content.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func waitForUI(_ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(2)
            while !condition() && Date() < deadline {
                // Wait for the hover delay without mixing physical input into the synthetic sequence.
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            return condition()
        }
        func hoverUntilHint(_ control: NSButton) throws {
            let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
            control.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, trackingNumber: 0, userData: nil)!)
            let shown = waitForUI {
                let hints = NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                    .compactMap { $0 as? NSTextField }.filter { $0.identifier?.rawValue == "history.action-hint-text" }
                return hints.count == 1 && hints.first?.stringValue == control.toolTip
            }
            try require(shown, "Missing \(control.toolTip ?? "") hint at \(window.convertPoint(toScreen: point)), active: \(ActionHoverHint.shared.isActive(for: control)), window visible: \(window.isVisible)")
        }
        let buttons = descendants(content).compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue == id.uuidString }
        func button(_ action: String) throws -> NSButton {
            guard let button = buttons.first(where: { $0.action == NSSelectorFromString(action) }) else {
                throw Failure(message: "Missing image card action \(action)")
            }
            return button
        }
        let body = try button("pinItem:"), bounds = body.bounds
        let points = [CGPoint(x: 18, y: 80), CGPoint(x: bounds.maxX - 18, y: 80), // checkerboard gutters
                      CGPoint(x: bounds.midX - 20, y: 80), CGPoint(x: bounds.midX, y: 80), // clear / opaque pixels
                      CGPoint(x: 16, y: bounds.maxY - 20)] // footer caption
        for (index, point) in points.enumerated() {
            try click(body, at: point)
            try require(pins.count == index + 1 && pins.last == id && copies == 0 && store.items.count == 1,
                        "Image card click at \(point) did not exclusively pin the original item once")
        }
        // Sample the inset of each button, away from its glyph, to check the immediate hover fill.
        func insetPixel(_ button: NSButton) throws -> NSColor {
            let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds)!
            button.cacheDisplay(in: button.bounds, to: bitmap)
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 5, y: bitmap.pixelsHigh / 2) else {
                throw Failure(message: "Missing history button hover pixel")
            }
            return color
        }
        for action in ["toggleHistoryPin:", "editImage:", "copyItem:", "removeItem:"] {
            let control = try button(action)
            @MainActor func hover(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                       trackingNumber: 0, userData: nil)!
            }
            control.mouseExited(with: hover(.mouseExited))
            let idle = try insetPixel(control)
            control.mouseEntered(with: hover(.mouseEntered))
            let active = try insetPixel(control)
            control.mouseExited(with: hover(.mouseExited))
            let restored = try insetPixel(control)
            try require(active != idle && restored == idle, "Card action did not highlight on hover and clear on exit: \(action)")
        }
        let edit = try button("editImage:")
        let annotate = SelectionButton(L("标注"), symbol: SelectionButton.annotationSymbol) {}
        try require(edit.toolTip == annotate.toolTip && edit.image?.tiffRepresentation == annotate.image?.tiffRepresentation
                    && edit.accessibilityLabel() == LF("标注图片：%@", store.items[0].title),
                    "History image annotation must match the pin action and identify the image")
        try hoverUntilHint(edit)
        try click(edit, at: CGPoint(x: edit.bounds.midX, y: edit.bounds.midY))
        try require(edits == [id] && pins.count == points.count && copies == 0 && store.items.first?.id == id,
                    "Editing an image must open that record once and preserve it")
        let copy = try button("copyItem:"), remove = try button("removeItem:")
        try hoverUntilHint(body)
        try hoverUntilHint(copy)
        try click(copy, at: CGPoint(x: copy.bounds.midX, y: copy.bounds.midY))
        try require(copies == 1 && pins.count == points.count && board.data(forType: .png) != nil && store.items.count == 1,
                    "Copy click did not exclusively copy the image")
        try hoverUntilHint(remove)
        try click(remove, at: CGPoint(x: remove.bounds.midX, y: remove.bounds.midY))
        try require(store.items.isEmpty && copies == 1 && pins.count == points.count, "Delete click also copied or pinned")
        print("PASS: image card click target verification completed")
    }
    @MainActor private static func textHistoryActions() throws {
        let store = RecentContentStore()
        let rich = NSAttributedString(string: "Copy 中文", attributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.systemRed])
        store.addText(rich)
        let item = store.items[0]
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); AppLocalization.language = .simplifiedChinese }
        board.setString("Unchanged until Copy", forType: .string)
        var pinned = 0, copies = 0
        let history = RecentContentWindowController(store: store, pasteboard: board, onCopy: { copies += 1 }) { _ in pinned += 1 }
        defer { history.close() }
        history.showWindow(nil)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func button(_ action: String) throws -> NSButton {
            guard let button = descendants(history.window!.contentView!).compactMap({ $0 as? NSButton }).first(where: {
                $0.identifier?.rawValue == item.id.uuidString && $0.action == NSSelectorFromString(action)
            }) else { throw Failure(message: "Missing text action: \(action)") }
            return button
        }
        let body = try button("pinItem:")
        try require(body.toolTip == L("贴出这条记录"), "Text card body must match image cards by pinning")
        body.performClick(nil)
        try require(pinned == 1 && copies == 0 && board.string(forType: .string) == "Unchanged until Copy",
                    "Pinning text must not copy or paste it")
        try button("copyItem:").performClick(nil)
        guard let copied = ImageToolsUI.clipboardText(from: board) else { throw Failure(message: "Missing copied text") }
        try require(copies == 1 && pinned == 1 && history.window?.isVisible == true
                    && board.string(forType: .string) == rich.string && board.data(forType: .rtf) != nil
                    && (copied.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 28,
                    "Copy must preserve plain/rich text and leave history open without pinning")
        for language in [AppLanguagePreference.simplifiedChinese, .english] {
            AppLocalization.language = language
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                history.window?.appearance = NSAppearance(named: appearance)
                for width: CGFloat in [460, 600, 880] {
                    history.window?.setContentSize(CGSize(width: width, height: 420))
                    history.reload()
                    let content = history.window!.contentView!
                    content.layoutSubtreeIfNeeded()
                    try verifyAmbientLayout(history.window!)
                    let views = descendants(content)
                    try require(!views.contains { $0.identifier?.rawValue.hasPrefix("history.paste") == true }
                                && !views.compactMap({ $0 as? NSButton }).contains { $0.action == NSSelectorFromString("pasteItem:") },
                                "Removed direct-paste controls, target or permission reminder remain")
                    let actions = views.compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue == item.id.uuidString }
                    try require(actions.count == 4 && Set(actions.compactMap { $0.action.map(NSStringFromSelector) })
                                == Set(["pinItem:", "toggleHistoryPin:", "copyItem:", "removeItem:"]),
                                "Text history must expose desktop pin, history pin, copy and delete actions")
                    let copy = try button("copyItem:"), remove = try button("removeItem:")
                    try require(copy.toolTip == L("复制这条记录") && remove.toolTip == L("删除这条记录"),
                                "Retained text actions lost localized hover hints")
                    for card in views.filter({ $0.identifier?.rawValue.hasPrefix("history.card.") == true }) {
                        try verifyCardFooter(card)
                    }
                    let historyScroll = views.compactMap { $0 as? NSScrollView }.first!
                    let filter = views.first { $0.identifier?.rawValue == "history.filter" }!
                    try require(historyScroll.frame.minY - filter.frame.maxY <= 56,
                                "Removed paste target left an empty header row")
                    if width == 460, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                        content.cacheDisplay(in: content.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])!.write(to:
                            URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-text-actions-\(language.rawValue)-\(appearance.rawValue).png"))
                    }
                }
            }
        }
        try require(store.items.count == 1 && store.items[0].id == item.id, "Pin or Copy changed history retention or recency")
        try button("removeItem:").performClick(nil)
        try require(store.items.isEmpty && pinned == 1 && copies == 1 && board.string(forType: .string) == rich.string,
                    "Delete changed the clipboard or triggered a pin/copy action")
        print("PASS: text history retains pin/copy/delete and rich/plain copying; direct paste, focus target and permission controls are absent")
    }
    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }
    @MainActor private static func verifyCardFeedback(_ button: NSButton) throws {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.enterExitEvent(with: type, location: button.convert(CGPoint(x: 30, y: 30), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: button.window!.windowNumber, context: nil,
                eventNumber: 1, trackingNumber: 0, userData: nil)!
        }
        func sample() throws -> (edge: NSColor, fill: NSColor) {
            let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds)!
            button.cacheDisplay(in: button.bounds, to: bitmap)
            // The 1 pt stroke is centered 2 pt inside the card. The preview starts at 12 pt.
            let scale = CGFloat(bitmap.pixelsWide) / button.bounds.width
            guard let rgb = bitmap.converting(to: .sRGB, renderingIntent: .default),
                  let edge = rgb.colorAt(x: Int(2 * scale), y: rgb.pixelsHigh / 2),
                  let fill = rgb.colorAt(x: Int(7 * scale), y: rgb.pixelsHigh / 2) else {
                throw Failure(message: "Cannot sample history card")
            }
            return (edge, fill)
        }
        button.mouseExited(with: event(.mouseExited))
        let idle = try sample()
        button.mouseEntered(with: event(.mouseEntered))
        let hover = try sample()
        button.highlight(true)
        let pressed = try sample()
        button.highlight(false)
        button.mouseExited(with: event(.mouseExited))
        let restored = try sample()
        try require(abs(idle.edge.greenComponent - idle.fill.greenComponent) < 0.26,
                    "Default history card border is too strong")
        try require(hover.edge.greenComponent > max(hover.edge.redComponent, hover.edge.blueComponent) + 0.025
                    && hover.fill != idle.fill, "History card hover must show a green border and tint")
        try require(pressed.edge != hover.edge && pressed.fill != hover.fill && restored == idle,
                    "History card press or pointer exit did not update both border and background")
    }
    @MainActor private static func verifyCardFooter(_ card: NSView) throws {
        guard let metadata = card.subviews.compactMap({ $0 as? NSTextField }).first(where: {
            $0.identifier?.rawValue.hasPrefix("history.metadata.") == true
        }), let copy = card.subviews.compactMap({ $0 as? NSButton }).first(where: {
            $0.action == NSSelectorFromString("copyItem:")
        }), let remove = card.subviews.compactMap({ $0 as? NSButton }).first(where: {
            $0.action == NSSelectorFromString("removeItem:")
        }) else { throw Failure(message: "Card footer is missing metadata or actions") }
        let actions = card.subviews.compactMap { $0 as? NSButton }.filter { $0.action != NSSelectorFromString("pinItem:") }
            .sorted { $0.frame.minX < $1.frame.minX }
        try require(actions.first?.action == NSSelectorFromString("toggleHistoryPin:")
                    && actions[0].frame.minX >= metadata.frame.maxX + 8,
                    "Pin to Top is missing or overlaps the caption")
        for (left, right) in zip(actions, actions.dropFirst()) {
            try require(left.frame.maxX + 4 <= right.frame.minX && left.frame.midY == right.frame.midY,
                        "History footer actions overlap or are not aligned")
        }
        for button in card.subviews.compactMap({ $0 as? NSButton }) where !button.isHidden {
            try require(!(button.toolTip ?? "").isEmpty, "Card action lacks a hover hint, including delete")
        }
        try require(abs(metadata.frame.midY - copy.frame.midY) < 0.5
                    && abs(copy.frame.midY - remove.frame.midY) < 0.5,
                    "Type/time, copy and delete must share the same footer row")
        try require(metadata.intrinsicContentSize.width <= metadata.bounds.width
                    && metadata.frame.maxX + 8 <= copy.frame.minX
                    && !copy.frame.intersects(remove.frame),
                    "Complete timestamp is clipped or overlaps footer actions")
    }
    @MainActor private static func verifyAmbientLayout(_ window: NSWindow) throws {
        try require(window.titlebarAppearsTransparent && window.styleMask.contains(.fullSizeContentView),
                    "History glow must extend beneath its transparent title bar")
        guard let content = window.contentView else { throw Failure(message: "History content is missing") }
        content.superview?.layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        let safe = window.contentLayoutRect
        try require(!safe.isEmpty && safe.height < content.bounds.height,
                    "History must reserve the native title bar's content-layout inset")
        for view in content.subviews where !view.isHidden && !view.frame.isEmpty {
            let frame = view.convert(view.bounds, to: nil)
            try require(safe.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                        "History content overlaps the title bar or escapes native layout bounds: \(view)")
        }
    }
    @MainActor private static func verifyActionHint(_ button: NSButton, snapshot: String, scope: String = "history") throws {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func bubble() -> NSView? {
            NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                .first { $0.identifier?.rawValue == "\(scope).action-hint" }
        }
        guard let explanation = button.toolTip, !explanation.isEmpty else { throw Failure(message: "Missing action description") }
        button.window!.makeKeyAndOrderFront(nil)
        button.scrollToVisible(button.bounds)
        button.updateTrackingAreas()
        try require(button.trackingAreas.contains { $0.options.contains(.activeAlways) && $0.options.contains(.mouseEnteredAndExited) },
                    "Action has no active hover tracking")
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: button.window!.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
        let leave = NSEvent.enterExitEvent(with: .mouseExited, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: button.window!.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
        button.mouseEntered(with: enter)
        button.mouseExited(with: leave)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        try require(bubble() == nil, "A cancelled hover displayed a stale hint")
        button.mouseEntered(with: enter)
        let pendingPoint = button.convert(CGPoint(x: button.bounds.maxX - 2, y: button.bounds.midY), to: nil)
        let pendingMove = NSEvent.mouseEvent(with: .mouseMoved, location: pendingPoint, modifierFlags: [], timestamp: 0,
            windowNumber: button.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
        button.mouseMoved(with: pendingMove)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let view = bubble(), let label = descendants(view).compactMap({ $0 as? NSTextField }).first else {
            throw Failure(message: "Hover did not display action hint: \(explanation)")
        }
        try require(label.stringValue == explanation, "Action hint has the wrong meaning")
        if scope == "history", let window = button.window, let panel = view.window {
            func checkPosition(at location: NSPoint) throws {
                let pointer = window.convertPoint(toScreen: location)
                let frame = panel.frame
                let dx = max(0, frame.minX - pointer.x, pointer.x - frame.maxX)
                let dy = max(0, frame.minY - pointer.y, pointer.y - frame.maxY)
                try require(hypot(dx, dy) <= 24 && !frame.contains(pointer),
                            "\(explanation): hint \(frame) is not beside the pointer \(pointer)")
            }
            try checkPosition(at: pendingPoint)
            let moved = button.convert(CGPoint(x: button.bounds.minX + 2, y: button.bounds.midY), to: nil)
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: moved, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
            let original = panel.frame
            button.mouseMoved(with: event)
            try checkPosition(at: moved)
            try require(panel.isVisible && panel.frame != original, "The visible hint did not follow the pointer")
        }
        let rendered = view.window!.contentView!
        let bitmap = rendered.bitmapImageRepForCachingDisplay(in: rendered.bounds)!
        rendered.cacheDisplay(in: rendered.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(snapshot + ".png"))
        button.mouseExited(with: leave)
        try require(bubble() == nil, "Action hint remained after leaving the button")
    }

    @MainActor private static func verifyFilterHints(_ control: NSSegmentedControl) throws {
        guard let window = control.window,
              let owner = control.trackingAreas.first(where: {
                  $0.owner is NSObject && $0.options.contains([.activeAlways, .mouseMoved, .inVisibleRect])
              })?.owner as? NSObject else { throw Failure(message: "Missing shared segment hint tracking") }
        var x: CGFloat = 0
        for index in 0..<control.segmentCount {
            let width = control.width(forSegment: index)
            let point = control.convert(CGPoint(x: x + width / 2, y: control.bounds.midY), to: nil)
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
            _ = owner.perform(NSSelectorFromString("mouseMoved:"), with: event)
            RunLoop.current.run(until: Date().addingTimeInterval(0.42))
            let panel = window.childWindows?.first { $0.contentView?.identifier?.rawValue == "patch.action-hint" }
            let label = panel?.contentView?.subviews.compactMap { $0 as? NSTextField }.first
            let expected = LF("筛选%@记录", control.label(forSegment: index)!)
            try require(label?.stringValue == expected && panel?.ignoresMouseEvents == true,
                        "Expected segment hint \(expected), got \(label?.stringValue ?? "nil")")
            x += width
        }
        ActionHoverHint.shared.dismiss(for: control)
    }

    @MainActor private static func verifyFilterClicks(_ filter: NSSegmentedControl, cardCount: () -> Int) throws {
        guard let window = filter.window else { throw Failure(message: "No history window for filter clicks") }
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let widths = (0..<filter.segmentCount).map { filter.width(forSegment: $0) }
        func trackColor() throws -> NSColor {
            guard let bitmap = filter.bitmapImageRepForCachingDisplay(in: filter.bounds) else {
                throw Failure(message: "Missing filter rendering")
            }
            filter.cacheDisplay(in: filter.bounds, to: bitmap)
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide - 10, y: bitmap.pixelsHigh / 2) else {
                throw Failure(message: "Missing unselected track color")
            }
            return color
        }
        let idle = try trackColor()
        filter.isHighlighted = true
        let pressed = try trackColor()
        filter.isHighlighted = false
        try require(pressed == idle, "Pressing the filter must not flash the entire track")
        for (index, count) in [(1, 3), (2, 9), (3, 0), (0, 12)] {
            let x = widths.prefix(index).reduce(0, +)
            let point = CGPoint(x: x + widths[index] / 2, y: filter.bounds.midY)
            try click(filter, at: point)
            try require(filter.selectedSegment == index && cardCount() == count,
                        "Expected segment \(index) and \(count) cards, got \(filter.selectedSegment) and \(cardCount()) at \(point), filter \(filter.frame), key \(window.isKeyWindow)")
            guard let bitmap = filter.bitmapImageRepForCachingDisplay(in: filter.bounds) else {
                throw Failure(message: "Missing filter rendering")
            }
            filter.cacheDisplay(in: filter.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / filter.bounds.width
            let sample = bitmap.converting(to: .sRGB, renderingIntent: .default)?
                .colorAt(x: Int((x + 7) * scale), y: bitmap.pixelsHigh / 2)
            try require(sample.map { $0.greenComponent > $0.redComponent + 0.06 && $0.greenComponent > $0.blueComponent + 0.04 } == true,
                        "The settings accent did not follow the selected segment \(index)")
        }
    }

    @MainActor private static func verifyInfoBubble(_ button: NSButton, explanation: String, snapshot: String) throws {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func visibleBubble() -> NSView? {
            NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                .first { $0.identifier?.rawValue == "history.action-hint" }
        }
        button.window!.makeKeyAndOrderFront(nil)
        button.updateTrackingAreas()
        try require(button.toolTip == explanation && button.accessibilityLabel() == explanation && button.accessibilityHelp() == explanation,
                    "Info must use one custom bubble and retain its accessible explanation")
        try require(button.trackingAreas.contains { $0.options.contains(.mouseEnteredAndExited) && $0.options.contains(.inVisibleRect) },
                    "Info button has no real hover tracking area")
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: button.window!.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
        let leave = NSEvent.enterExitEvent(with: .mouseExited, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: button.window!.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
        // Exercise the same event handlers used by AppKit tracking, without clicking the info button.
        button.mouseEntered(with: enter)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        try require(visibleBubble() == nil, "Information hint skipped the shared hover delay")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let bubble = visibleBubble(), let label = descendants(bubble).compactMap({ $0 as? NSTextField }).first else {
            throw Failure(message: "Hover did not display the shared explanation")
        }
        try require(label.stringValue == explanation, "Hover explanation is not localized")
        try require(bubble.bounds.width == label.bounds.width + 16 && bubble.bounds.height == label.bounds.height + 10
                    && bubble.bounds.width <= 296,
                    "Info bubble has oversized fixed padding or dimensions")
        let textSize = (explanation as NSString).boundingRect(with: CGSize(width: label.bounds.width - 4, height: 1000),
            options: [.usesLineFragmentOrigin], attributes: [.font: label.font!])
        try require(textSize.height <= label.bounds.height && label.bounds.height - textSize.height <= 5,
                    "Info explanation is clipped or retains oversized fixed height")
        let rendered = bubble.window!.contentView!
        let bitmap = rendered.bitmapImageRepForCachingDisplay(in: rendered.bounds)!
        rendered.cacheDisplay(in: rendered.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(snapshot + ".png"))
        print("INFO: \(snapshot) content size \(Int(bubble.bounds.width))×\(Int(bubble.bounds.height))")
        button.mouseExited(with: leave)
        try require(visibleBubble() == nil, "Moving off info did not close the bubble")
        button.performClick(nil)
        try require(visibleBubble() != nil, "Clicking info no longer opens the bubble")
        button.mouseExited(with: leave)
        try require(button.window!.makeFirstResponder(button) && button.window!.firstResponder === button,
                    "Info cannot receive keyboard focus")
        _ = button.accessibilityPerformPress()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let buttonCenter = button.window!.convertPoint(toScreen: point)
        try require(visibleBubble()?.window?.frame.insetBy(dx: -24, dy: -24).contains(buttonCenter) == true,
                    "Accessible info press did not open the explanation beside the button")
        button.mouseExited(with: leave)
    }
    @MainActor private static func preferences() throws {
        let old = Data("{\"version\":1,\"annotations\":{},\"shortcuts\":{},\"automaticClipboard\":false,\"recentLimit\":50}".utf8)
        let storage = MemoryPreferencesStorage(data: old)
        let store = PreferencesStore(storage: storage)
        try require(store.appearancePreference == .system, "Existing settings must keep system appearance")
        store.setAppearancePreference(.dark)
        let restored = PreferencesStore(storage: storage)
        try require(restored.appearancePreference == .dark, "User appearance did not persist")
        let session = RecentContentStore()
        try require(session.items.isEmpty && session.textLimit == 30 && session.imageLimit == 20 && session.videoLimit == 5,
                    "A new session inherited content or incorrect category limits")
        let keys = Set((try JSONSerialization.jsonObject(with: storage.data!) as! [String: Any]).keys)
        try require(keys == ["version", "annotations", "shortcuts", "appearance"], "Removed controls or content were persisted")
        print("PASS: existing settings migrate; only settings persist; new sessions have no history")
    }
    @MainActor private static func retention() throws {
        let store = RecentContentStore(limit: 3)
        for value in ["A", "B", "C", "D"] { store.addText(value) }
        try require(store.items.map(\.title) == ["D", "C", "B"], "Count eviction did not remove the oldest content")
        let ids = store.items.map(\.id)
        store.addText("B")
        try require(store.items.map(\.id) == ids, "Recopying changed history or duplicated content")
        store.remove(ids[1]); try require(store.items.map(\.title) == ["D", "B"], "Delete removed wrong record")
        store.setLimit(1); try require(store.items.map(\.title) == ["D"], "Changing count did not evict old content")
        store.clear(); try require(store.items.isEmpty && store.memoryUsage == 0, "Clear retained content")
        let small = RecentContentStore(memoryLimit: 12)
        small.addText("12345678"); small.addText("abcdefgh")
        try require(small.items.map(\.title) == ["abcdefgh"] && small.memoryUsage <= 12, "Memory budget was exceeded")
        small.addText("this is too large")
        try require(small.items.map(\.title) == ["abcdefgh"] && small.notice != nil, "Oversized content erased useful history")
        let mixed = RecentContentStore()
        mixed.addText("keep first"); mixed.addImage(fixture(), pixelScale: 2); mixed.addText("keep second")
        let textIDs = mixed.items.filter(RecentContentStore.Filter.text.includes).map(\.id)
        var changes = 0
        mixed.onChange = { changes += 1 }
        mixed.clear(.images)
        try require(mixed.items.map(\.id) == textIDs && changes == 1
                    && mixed.memoryUsage == mixed.items.reduce(0, { $0 + $1.memoryCost }),
                    "Image clear changed other records, memory accounting, or emitted repeated updates")
        mixed.addImage(fixture(), pixelScale: 2)
        let imageID = mixed.items[0].id
        mixed.clear(.text)
        try require(mixed.items.map(\.id) == [imageID], "Text clear removed the remaining image")
        mixed.clear()
        try require(mixed.items.isEmpty && mixed.memoryUsage == 0, "All clear did not release filtered content")
        print("PASS: count/memory eviction, deduplication, deletion, clear and oversized-content handling")
    }
    private static func dates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12))!
        for (seconds, expected) in [(0.0, "刚刚"), (59, "刚刚"), (60, "1 分钟前"), (3599, "59 分钟前"), (3600, "1 小时前"), (86399, "23 小时前")] {
            try require(RecentContentPresentation.timeLabel(now.addingTimeInterval(-seconds), now: now, calendar: calendar) == expected,
                        "Relative time boundary failed at \(seconds)")
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let lastYear = calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 40))!
        try require(RecentContentPresentation.timeLabel(yesterday, now: now, calendar: calendar) == "11月3日 12:00", "Same-year date should omit year")
        try require(RecentContentPresentation.timeLabel(lastYear, now: now, calendar: calendar) == "2025/12/31 23:40", "Cross-year date should show year")
        let midnight = calendar.startOfDay(for: now)
        try require(RecentContentPresentation.groupTitle(midnight, now: now, calendar: calendar) == "今天", "Today boundary is wrong")
        try require(RecentContentPresentation.groupTitle(midnight.addingTimeInterval(-1), now: now, calendar: calendar) == "昨天", "Yesterday boundary is wrong")
        try require(RecentContentPresentation.groupTitle(calendar.date(byAdding: .day, value: -2, to: now)!, now: now, calendar: calendar) == "11月2日", "Older groups must use a concrete same-year date")
        try require(RecentContentPresentation.groupTitle(lastYear, now: now, calendar: calendar) == "2025年12月31日", "Older groups lost their cross-year date")
        var daylightCalendar = calendar; daylightCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let afterFallback = daylightCalendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 0, minute: 30))!
        let longYesterday = daylightCalendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 10))!
        try require(afterFallback.timeIntervalSince(longYesterday) > 86400
                    && RecentContentPresentation.groupTitle(longYesterday, now: afterFallback, calendar: daylightCalendar) == "昨天",
                    "Yesterday grouping used elapsed hours instead of a local calendar day")
        try require(RecentContentPresentation.timeLabel(now.addingTimeInterval(10), now: now, calendar: calendar) == "刚刚", "Clock rollback produced a negative age")
        print("PASS: relative-time thresholds, local midnight grouping and cross-year labels")
    }
    private static func fixture() -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 360, height: 200))
        return context.makeImage()!
    }
    @MainActor private static func clipboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = RecentContentStore()
        let monitor = RecentClipboardMonitor(store: store, pasteboard: board)
        defer { monitor.setEnabled(false) }
        func copy(_ value: String) {
            board.clearContents(); board.setString(value, forType: .string)
        }
        copy("current clipboard\nwith line breaks")
        monitor.poll(); try require(store.items.isEmpty, "Disabled monitor read clipboard")
        monitor.setEnabled(true)
        try require(store.items.first?.title == "current clipboard\nwith line breaks", "Enabling did not import the current clipboard")
        monitor.poll(); try require(store.items.count == 1, "Unchanged clipboard was duplicated")
        store.clear(); monitor.poll(); try require(store.items.isEmpty, "Clear re-imported an unchanged clipboard")
        copy("copy immediately before clear"); store.clear(); monitor.poll()
        try require(store.items.isEmpty, "Clear raced with the polling timer and restored pending clipboard content")
        copy("later copy"); monitor.poll(); try require(store.items.count == 1, "New content was not imported")
        monitor.setEnabled(false); copy("copied while off"); monitor.poll()
        try require(store.items.count == 1, "Monitor kept collecting while off")
        monitor.setEnabled(true); try require(store.items.first?.title == "copied while off", "Re-enabling missed current content")
        copy("concealed fixture")
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        monitor.poll(); try require(store.items.count == 2, "Concealed clipboard was retained")
        let image = fixture()
        store.clear(); store.addImage(image, pixelScale: 2)
        try ImageToolsUI.copyPNG(image, pixelScale: 2, to: board); monitor.poll()
        try require(store.items.count == 1, "Automatic polling duplicated Patch's own capture")
        guard case .image(let data, let size, let scale) = store.items[0].content,
              let restored = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw Failure(message: "Image record cannot be decoded")
        }
        try require(size == CGSize(width: 400, height: 240) && scale == 2 && restored.width == 400 && restored.height == 240,
                    "Stored image lost export pixels or screen scale")
        let tools = ImageToolsCoordinator()
        tools.pinImage(restored, pixelScale: scale, recordsHistory: false)
        defer { tools.closeAll() }
        let pin = NSApp.windows.first { $0.title == "Patch · 图片贴图" }!
        guard let content = pin.contentView,
              let unusedScroll = content.subviews.compactMap({ $0 as? NSScrollView }).first else {
            throw Failure(message: "History pin has no native image presentation")
        }
        // Transparent fixture margins have no border; opaque images reserve one point per edge.
        let frameWidth: CGFloat = ImageToolsUI.hasTransparentPixels(restored) ? 0 : 2
        let expected = CGSize(width: 200 + frameWidth, height: 120 + frameWidth)
        try require(content.bounds.width >= expected.width && content.bounds.width <= expected.width + 1
                    && content.bounds.height >= expected.height && content.bounds.height <= expected.height + 1
                    && pin.frame == pin.frame.integral && unusedScroll.isHidden && unusedScroll.documentView == nil,
                    "History pin changed Retina size or retained a scrolling image viewport: \(content.bounds)")
        store.clear(); try require(pin.isVisible, "Clearing history closed a desktop pin")
        monitor.poll(); try require(store.items.isEmpty, "Clearing history restored the current clipboard unexpectedly")
        store.addImage(image, pixelScale: 2)
        copy("pending text survives image clear")
        store.clear(.images); monitor.poll()
        try require(store.items.map(\.title) == ["pending text survives image clear"],
                    "Image clear discarded pending clipboard text or restored removed images")
        try ImageToolsUI.copyPNG(image, pixelScale: 2, to: board)
        store.clear(.text); monitor.poll()
        try require(store.items.count == 1 && RecentContentStore.Filter.images.includes(store.items[0]),
                    "Text clear discarded a pending clipboard image")
        store.clear(.images); monitor.poll()
        try require(store.items.isEmpty, "Filtered clear re-imported the unchanged clipboard")
        copy("new copy after filtered clear"); monitor.poll()
        try require(store.items.map(\.title) == ["new copy after filtered clear"],
                    "Filtered clear stopped subsequent clipboard collection")
        store.clear()
        store.addText("oldest text must survive")
        for scale in 1...19 { store.addImage(image, pixelScale: CGFloat(scale)) }
        try ImageToolsUI.copyPNG(image, pixelScale: 20, to: board)
        store.clear(.images); monitor.poll()
        try require(store.items.map(\.title) == ["oldest text must survive"],
                    "Clearing a full history evicted another category before removing pending images")
        store.clear()
        store.addText("oldest retained text")
        for scale in 1...19 { store.addImage(image, pixelScale: CGFloat(scale)) }
        copy("new pending text")
        store.clear(.images); monitor.poll()
        try require(store.items.map(\.title) == ["new pending text", "oldest retained text"],
                    "Pending text was imported before filtered clear released history capacity")
        store.clear()
        store.addImage(image, pixelScale: 2)
        let oldestImageID = store.items[0].id
        for index in 1...19 { store.addText("text \(index)") }
        copy("new pending text to discard")
        store.clear(.text); monitor.poll()
        try require(store.items.map(\.id) == [oldestImageID],
                    "Clearing a full text tab evicted the oldest image")
        print("PASS: startup/current clipboard, running/off transitions, concealed filtering, own-copy dedup, full pixels and original-size pinning")
        print("PASS: scoped clear preserves other types and pending copies, including full 20-item histories")
    }
    @MainActor private static func richTextHistory() throws {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let store = RecentContentStore()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let monitor = RecentClipboardMonitor(store: store, pasteboard: board)
        defer { monitor.setEnabled(false) }
        let rich = NSMutableAttributedString(string: "中文斜体 Patch", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.systemRed, .obliqueness: 0.2])
        store.addText(rich.string)
        ImageToolsUI.onCompletedRichText = { store.addText($0) }
        defer { ImageToolsUI.onCompletedRichText = nil }
        let coordinator = ImageToolsCoordinator()
        defer { coordinator.closeAll() }
        coordinator.pinText(rich)
        try require(store.items.count == 2 && store.items[0].richText != nil,
                    "Formatting-only edit did not create a distinct rich history entry")
        let richID = store.items[0].id
        store.addText(rich)
        try require(store.items.count == 2 && store.items[0].id == richID, "Identical rich content duplicated history")
        var pinnedRich: NSAttributedString?
        let history = RecentContentWindowController(store: store, pasteboard: board) { item in
            if let styled = item.richText { pinnedRich = styled; coordinator.pinText(styled, recordsHistory: false) }
        }
        defer { history.close() }
        history.showWindow(nil)
        history.window?.contentView?.layoutSubtreeIfNeeded()
        guard let button = descendants(history.window!.contentView!).compactMap({ $0 as? NSButton }).first(where: {
            $0.identifier?.rawValue == richID.uuidString && $0.toolTip == "复制这条记录"
        }) else { throw Failure(message: "Rich history copy button missing") }
        button.performClick(nil)
        let pinButton = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }.first {
            $0.identifier?.rawValue == richID.uuidString && $0.action == NSSelectorFromString("pinItem:")
        }
        pinButton?.performClick(nil)
        try require(pinnedRich.map { ImageToolsUI.textIsItalic($0.attributes(at: 0, effectiveRange: nil)) } == true,
                    "History pin action discarded rich text")
        guard let pasted = ImageToolsUI.clipboardText(from: board),
              let font = pasted.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            throw Failure(message: "History copy did not include rich text")
        }
        try require(pasted.string == rich.string && font.pointSize == 28 && NSFontManager.shared.traits(of: font).contains(.boldFontMask)
            && ImageToolsUI.textIsItalic(pasted.attributes(at: 0, effectiveRange: nil)), "History copy lost font size, bold or Chinese italic")
        monitor.setEnabled(true)
        try require(store.items.count == 2, "Importing our own rich clipboard duplicated history")
        rich.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: NSRange(location: 0, length: rich.length))
        store.addText(rich)
        try require(store.items.count == 3, "Color-only edit did not create a new history record")
        let immutableColor = store.items.first { $0.id == richID }!.richText!.attribute(.foregroundColor, at: 0, effectiveRange: nil) as! NSColor
        try require(immutableColor.usingColorSpace(.deviceRGB)!.redComponent > 0.8, "Editing new text mutated an older record")
        let limited = RecentContentStore(textMemoryLimit: 32)
        limited.addText("keep"); limited.addText(rich)
        try require(limited.items.count == 1 && limited.items[0].title == "keep" && limited.notice != nil,
                    "Rich text bypassed the existing memory quota")
        let appearance = NSApp.appearance
        defer { NSApp.appearance = appearance }
        let adaptive = NSAttributedString(string: "Default styled text", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.labelColor])
        NSApp.appearance = NSAppearance(named: .darkAqua)
        store.addText(adaptive)
        let adaptiveID = store.items[0].id
        let total = store.items.count
        try require((store.items[0].richText?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.isEqual(NSColor.labelColor) == true,
                    "History resolved default text into a fixed dark-mode color")
        NSApp.appearance = NSAppearance(named: .aqua)
        store.addText(adaptive)
        try require(store.items.count == total, "Appearance change duplicated default-color rich history")
        history.reload()
        let adaptiveCopy = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }.first {
            $0.identifier?.rawValue == adaptiveID.uuidString && $0.action == NSSelectorFromString("copyItem:")
        }!
        adaptiveCopy.performClick(nil)
        let exported = try NSAttributedString(data: board.data(forType: .rtf)!,
            options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        try require(exported.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil,
                    "History copy exported default text as a fixed color")
        monitor.poll()
        try require(store.items.count == total, "Reimporting automatic-color rich text duplicated history")
        history.reload()
        let content = history.window!.contentView!
        content.layoutSubtreeIfNeeded()
        let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-rich-text.png"))
        print("PASS: rich history preserves styles and adaptive default color, exports automatic color, deduplicates across themes and obeys quotas")
    }

    @MainActor private static func themesAndWindows() throws {
        var fixtureDate = Date().addingTimeInterval(-172800)
        let store = RecentContentStore(now: { fixtureDate })
        store.addText("前天的笔记\n记录一下新的设计想法。")
        fixtureDate = Date()
        store.addText("会议记录\n明天下午讨论界面设计。\n这是一条可重新贴出的文字记录。")
        store.addImage(fixture(), pixelScale: 2)
        var pinnedID: UUID?
        var displayDate = Date()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let monitor = RecentClipboardMonitor(store: store, pasteboard: board)
        monitor.setEnabled(true)
        defer { monitor.setEnabled(false) }
        let history = RecentContentWindowController(store: store, now: { displayDate }, pasteboard: board,
            onCopy: { monitor.acknowledgeCopy() }) { pinnedID = $0.id }
        store.onChange = { [weak history] in history?.reload() }
        let preferences = PreferencesStore(storage: MemoryPreferencesStorage())
        let home = HomeWindowController(hotKeys: HotKeys(backend: HistoryTestHotKeys()), store: preferences,
                                        onSave: {}, onLaunch: { _ in })
        defer { history.close(); home.close(); NSApp.appearance = nil }
        for choice in [AppAppearancePreference.light, .dark] {
            NSApp.appearance = choice.appearance
            for controller in [history as NSWindowController, home] { controller.showWindow(nil) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            for controller in [history as NSWindowController, home] {
                controller.window?.contentView?.needsLayout = true
                controller.window?.contentView?.layoutSubtreeIfNeeded()
            }
            try verifyAmbientLayout(history.window!)
            let toolbar = SelectionToolbar()
            let ordinary = SelectionButton("复制", symbol: "doc.on.doc") {}
            let selected = SelectionButton("完成", symbol: "checkmark") {}; selected.isPrimaryAction = true
            toolbar.rows = [[ordinary, selected]]
            toolbar.frame.size = toolbar.arrange(maxWidth: 400)
            let toolbarWindow = NSWindow(contentRect: toolbar.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            toolbarWindow.isReleasedWhenClosed = false; toolbarWindow.contentView = toolbar
            toolbarWindow.orderFrontRegardless()
            defer { toolbarWindow.close() }
            toolbar.layoutSubtreeIfNeeded()
            try verifyActionHint(ordinary, snapshot: "shared-toolbar-hint-\(choice.rawValue)", scope: "patch")
            try require(toolbar.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (choice == .dark ? .darkAqua : .aqua),
                        "Toolbar forces a different appearance from the app")
            let appearance = choice.appearance!
            var foreground: NSColor!, background: NSColor!
            appearance.performAsCurrentDrawingAppearance {
                foreground = ToolbarPalette.ink.usingColorSpace(.sRGB)
                background = ToolbarPalette.surface.usingColorSpace(.sRGB)
            }
            func luminance(_ color: NSColor) -> CGFloat {
                let values = [color.redComponent, color.greenComponent, color.blueComponent].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                return values[0] * 0.2126 + values[1] * 0.7152 + values[2] * 0.0722
            }
            let first = luminance(foreground), second = luminance(background)
            try require((max(first, second) + 0.05) / (min(first, second) + 0.05) >= 4.5, "Toolbar text contrast is too low")
            let content = history.window!.contentView!
            let bodies = descendants(content).compactMap { $0 as? NSButton }.filter { $0.action == NSSelectorFromString("pinItem:") }
            try require(bodies.count == store.items.count, "Missing image or text card")
            for body in bodies { try verifyCardFeedback(body) }
            print("PASS: \(choice.rawValue) image and text cards show subtle borders, green hover, press and pointer exit")
            guard let filter = content.subviews.compactMap({ $0 as? NSSegmentedControl }).first else {
                throw Failure(message: "Missing history filter")
            }
            let header = CGRect(x: 0, y: filter.frame.minY - 12, width: content.bounds.width, height: filter.frame.height + 24)
            guard let preview = content.bitmapImageRepForCachingDisplay(in: header) else {
                throw Failure(message: "Cannot render history header")
            }
            let scale = CGFloat(preview.pixelsWide) / header.width
            appearance.performAsCurrentDrawingAppearance {
                content.cacheDisplay(in: header, to: preview)
            }
            // Convert the bitmap first. colorAt alone labels the display's RGB values as generic RGB.
            guard let srgb = preview.converting(to: .sRGB, renderingIntent: .default),
                  let fill = srgb.colorAt(x: Int((filter.frame.minX + 7) * scale), y: srgb.pixelsHigh / 2) else {
                throw Failure(message: "Cannot sample the selected filter")
            }
            let contrast = 1.05 / (luminance(fill) + 0.05)
            try require(contrast >= 4.5, "Selected filter contrast is too low in \(choice.rawValue): \(contrast)")
            print("PASS: \(choice.rawValue) filter contrast \(String(format: "%.2f", contrast)):1")
            try preview.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-header-\(choice.rawValue).png"))
            if let bitmap = toolbar.bitmapImageRepForCachingDisplay(in: toolbar.bounds) {
                toolbar.cacheDisplay(in: toolbar.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to:
                    URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("toolbar-\(choice.rawValue).png"))
            }
            for (name, controller) in [("history", history as NSWindowController), ("home", home)] {
                let content = controller.window!.contentView!
                try require(content.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (choice == .dark ? .darkAqua : .aqua), "Window ignores app appearance: \(name), requested=\(choice.rawValue), app=\(String(describing: NSApp.appearance?.name)), window=\(String(describing: controller.window?.appearance?.name)), actual=\(content.effectiveAppearance.name)")
                let rendered = content.superview ?? content
                guard let bitmap = rendered.bitmapImageRepForCachingDisplay(in: rendered.bounds) else { throw Failure(message: "Cannot render window") }
                appearance.performAsCurrentDrawingAppearance {
                    rendered.cacheDisplay(in: rendered.bounds, to: bitmap)
                }
                let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("\(name)-\(choice.rawValue).png")
                try bitmap.representation(using: .png, properties: [:])!.write(to: url)
            }
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let targetID = store.items[0].id
        let rowButtons = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
            .filter { $0.identifier?.rawValue == targetID.uuidString }
        try require(Set(rowButtons.compactMap { $0.action.map(NSStringFromSelector) }) == ["pinItem:", "toggleHistoryPin:", "editImage:", "copyItem:", "removeItem:"],
                    "Image card must expose desktop pin, history pin, edit, copy and delete")
        let allButtons = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
        for (index, meaning) in ["复制这条记录", "删除这条记录", "贴出这条记录", "清空所有分类的记录，保留置顶记录", "标注"].enumerated() {
            guard let button = allButtons.first(where: { $0.toolTip == meaning }) else {
                throw Failure(message: "Missing action for hover verification: \(meaning)")
            }
            try verifyActionHint(button, snapshot: "action-hint-\(index)")
        }
        print("PASS: copy, delete, pin and Clear display hover descriptions; leaving cancels pending and visible hints")
        let beforeCopy = store.items.map(\.id)
        let copyButton = rowButtons.first { $0.toolTip == "复制这条记录" }!
        copyButton.performClick(nil)
        let copiedImage = ImageToolsUI.clipboardImage(from: board)
        try require(copiedImage?.image.width == 400 && copiedImage?.image.height == 240 && copiedImage?.pixelScale == 2,
                    "Direct image copy lost full resolution or Retina scale")
        monitor.poll()
        try require(store.items.map(\.id) == beforeCopy && pinnedID == nil && copyButton.toolTip == "已复制",
                    "Copy pinned, reordered, duplicated history, or omitted success feedback")
        let textItem = store.items.first { if case .text = $0.content { return true }; return false }!
        let textCopy = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue == textItem.id.uuidString && $0.toolTip == "复制这条记录" }!
        textCopy.performClick(nil)
        guard case .text(let originalText) = textItem.content else { throw Failure(message: "Missing text fixture") }
        try require(board.string(forType: .string) == originalText && board.data(forType: .png) == nil,
                    "Direct text copy lost original text or retained stale image data")
        monitor.poll()
        try require(store.items.map(\.id) == beforeCopy && pinnedID == nil, "Text copy modified history or pinned content")
        store.addImage(fixture(), pixelScale: nil)
        let unknownScaleIDs = store.items.map(\.id)
        let unknownScaleCopy = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue == unknownScaleIDs[0].uuidString && $0.toolTip == "复制这条记录" }!
        unknownScaleCopy.performClick(nil); monitor.poll()
        try require(store.items.map(\.id) == unknownScaleIDs, "Copying an image with unknown scale duplicated history")
        store.remove(unknownScaleIDs[0])
        rowButtons.first { $0.toolTip == "贴出这条记录" }?.performClick(nil)
        try require(pinnedID == targetID, "History row did not pin its selected item")
        rowButtons.first { $0.toolTip == "删除这条记录" }?.performClick(nil)
        try require(!store.items.contains { $0.id == targetID }, "Delete button did not remove its selected item")
        let labels = descendants(history.window!.contentView!).compactMap { $0 as? NSTextField }.map(\.stringValue)
        try require(labels.contains("今天") && labels.contains(RecentContentPresentation.groupTitle(store.items.last!.date, now: displayDate)), "History must group local days without a separate empty section")
        try require(labels.contains("共 2 条") && !labels.contains { $0.contains("退出后") }, "Chinese header should show only its count")
        let info = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue == "history.info" }!
        guard let filter = descendants(history.window!.contentView!).compactMap({ $0 as? NSSegmentedControl }).first else {
            throw Failure(message: "Missing history filter")
        }
        try verifyFilterHints(filter)
        try verifyInfoBubble(info, explanation: "最多保留 30 条文字、20 张图片和 5 个视频。内容较大时，保留数量可能减少。\n\n最多置顶 4 条，计入各类上限。清空和自动清理都会保留置顶记录。\n\n退出 Patch 会清空所有记录，保留原视频。", snapshot: "info-hover-chinese")

        displayDate = Calendar.current.date(byAdding: .day, value: 1, to: displayDate)!
        _ = history.perform(NSSelectorFromString("timeContextChanged"))
        let tomorrowLabels = descendants(history.window!.contentView!).compactMap { $0 as? NSTextField }.map(\.stringValue)
        try require(!tomorrowLabels.contains("今天") && tomorrowLabels.contains("昨天"), "Open history did not regroup when local midnight passed")
        displayDate = Date(); history.reload()
        func cards() -> [NSView] {
            descendants(history.window!.contentView!).filter { $0.identifier?.rawValue.hasPrefix("history.card.") == true }
        }
        // Add records to verify a dense two-column default and three columns after widening.
        store.addText("another item"); store.addText("last item"); history.reload()
        history.window!.contentView!.layoutSubtreeIfNeeded()
        let defaultCards = cards()
        try require(defaultCards.count == 4 && abs(defaultCards[0].frame.minY - defaultCards[1].frame.minY) < 1,
                    "Default history cards do not share a two-column row")
        try require(defaultCards[0].frame.width > 230, "History preview is too small at default width")
        for card in defaultCards { try verifyCardFooter(card) }
        history.window!.setContentSize(CGSize(width: 880, height: 560))
        history.window!.contentView!.layoutSubtreeIfNeeded()
        let wideCards = cards()
        try require(abs(wideCards[0].frame.minY - wideCards[2].frame.minY) < 1, "Wide history must use three columns")
        history.window!.setContentSize(CGSize(width: 460, height: 340))
        history.window!.contentView!.layoutSubtreeIfNeeded()
        try require(Set(cards().map { $0.frame.minX }).count == 1,
                    "Narrow history must use one column for complete footer metadata")
        for card in cards() { try verifyCardFooter(card) }
        let clear = descendants(history.window!.contentView!).compactMap { $0 as? NSButton }
            .first { $0.identifier?.rawValue == "history.clear" }!
        clear.performClick(nil)
        try require(store.items.isEmpty, "Clear-all button left records behind")
        try require(!descendants(history.window!.contentView!).contains { $0.identifier?.rawValue.hasPrefix("history.group.") == true },
                    "Empty history displays empty date groups")
        store.clear(); store.clear(); store.addText("after clearing"); history.reload()
        NSApp.appearance = nil
        try require(NSApp.appearance == nil, "System appearance mode was not restored")
        print("PASS: card pin/delete/clear, responsive columns, midnight regrouping, light/dark/system rendering and toolbar contrast")
    }
    @MainActor private static func englishHistory() throws {
        AppLocalization.language = .english
        defer { AppLocalization.language = .simplifiedChinese; NSApp.appearance = nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12))!
        for (seconds, expected) in [(0.0, "Just now"), (60, "1 minute ago"), (120, "2 minutes ago"), (3600, "1 hour ago"), (7200, "2 hours ago")] {
            try require(RecentContentPresentation.timeLabel(now.addingTimeInterval(-seconds), now: now, calendar: calendar) == expected,
                        "English relative time or plural failed at \(seconds)")
        }
        let old = calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 40))!
        try require(RecentContentPresentation.timeLabel(old, now: now, calendar: calendar) == "2025-12-31 23:40", "English cross-year time lost its year")
        var captureDate = old
        let store = RecentContentStore(now: { captureDate })
        store.addImage(fixture(), pixelScale: 2)
        captureDate = now.addingTimeInterval(-120)
        let rawText = "会议记录 / Meeting notes\nOriginal copied text stays unchanged."
        store.addText(rawText)
        let history = RecentContentWindowController(store: store, now: { now }) { _ in }
        store.onChange = { [weak history] in history?.reload() }
        defer { history.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        history.window!.setContentSize(CGSize(width: 460, height: 540))
        for choice in [AppAppearancePreference.light, .dark] {
            NSApp.appearance = choice.appearance; history.showWindow(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let content = history.window!.contentView!
            content.layoutSubtreeIfNeeded()
            let labels = descendants(content).compactMap { $0 as? NSTextField }
            try require(history.window!.title == "Patch · Clipboard History", "English history title was not localized")
            try require(labels.contains { $0.stringValue == "Today" } && labels.contains { $0.stringValue == "Dec 31, 2025" }, "English labels broke concrete-date grouping")
            let count = labels.first { $0.identifier?.rawValue == "history.count" }!
            try require(count.stringValue == "2 items" && count.fittingSize.width <= count.bounds.width,
                        "English count overflows the narrow toolbar")
            let buttons = descendants(content).compactMap { $0 as? NSButton }
            let annotate = buttons.first { $0.action == NSSelectorFromString("editImage:") }
            try require(annotate?.toolTip == "Annotate" && annotate?.accessibilityLabel()?.hasPrefix("Annotate image: ") == true,
                        "English image annotation name is inconsistent")
            let clear = buttons.first { $0.identifier?.rawValue == "history.clear" }!
            try require(clear.title == "Clear" && clear.fittingSize.width <= clear.bounds.width, "English clear button is clipped")
            let info = buttons.first { $0.identifier?.rawValue == "history.info" }!
            try verifyInfoBubble(info, explanation: "Keeps up to 30 text clips, 20 images and 5 videos. Larger items may reduce these totals.\n\nPin up to 4 items across categories. Pinned items count toward the limits. Both Clear and automatic cleanup keep them.\n\nQuitting Patch clears all history, including pinned items. Original video files are kept.", snapshot: "info-hover-english-\(choice.rawValue)")
            try require(info.frame.maxX < clear.frame.minX && count.frame.maxX < info.frame.minX,
                        "Count, info and clear controls overlap in the narrow window")
            try require(!labels.contains { $0.stringValue.contains("quit") }, "The exit explanation should not remain visible as a header line")

            let cards = descendants(content).filter { $0.identifier?.rawValue.hasPrefix("history.card.") == true }
            for item in store.items {
                let caption = "\(item.kindTitle) · \(RecentContentPresentation.timeLabel(item.date, now: now))"
                guard let card = cards.first(where: { $0.identifier?.rawValue == "history.card.\(item.id.uuidString)" }),
                      let metadata = card.subviews.compactMap({ $0 as? NSTextField }).first(where: {
                          $0.identifier?.rawValue == "history.metadata.\(item.id.uuidString)"
                      }) else { throw Failure(message: "English card is missing its metadata label") }
                try require(metadata.stringValue == caption, "English card shortened its complete type/time caption")
                try verifyCardFooter(card)
            }
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw Failure(message: "Cannot render English history") }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-english-\(choice.rawValue).png"))
        }
        guard case .text(let retained) = store.items[0].content else { throw Failure(message: "English history lost text") }
        try require(retained == rawText, "Language switching translated user clipboard content")
        store.remove(store.items[1].id)
        let one = descendants(history.window!.contentView!).compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "history.count" }!
        try require(one.stringValue == "1 item", "English item count has incorrect singular")
        print("PASS: English history, singular/plural time and counts, unchanged user text and narrow-window layout")
    }

    @MainActor private static func pinnedHistory() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); NSApp.appearance = nil; AppLocalization.language = .simplifiedChinese }
        let store = RecentContentStore()
        store.addText("项目周会\n周三 10:00，三楼会议室")
        let text = store.items[0].id
        store.addImage(DemoImage.make(), pixelScale: 2)
        let photo = store.items[0].id
        store.addText("整理今天的评审意见，更新设计稿。")
        store.addText("请在周五前确认下周的会议时间。")
        let original = store.items.map(\.id)
        var desktopPins = 0
        let history = RecentContentWindowController(store: store, pasteboard: board, onCopy: {}) { _ in desktopPins += 1 }
        defer { history.close() }
        store.onChange = { [weak history] in history?.reload() }
        let window = history.window!, content = window.contentView!
        window.setContentSize(CGSize(width: 600, height: 600))
        history.showWindow(nil)
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let clear = views(content).first { $0.identifier?.rawValue == "history.clear" } as! NSButton
        let filter = views(content).compactMap { $0 as? NSSegmentedControl }.first!
        func choose(_ index: Int) {
            filter.selectedSegment = index
            filter.sendAction(filter.action, to: filter.target)
            content.layoutSubtreeIfNeeded()
        }
        func buttons() -> [NSButton] {
            views(content).compactMap { $0 as? NSButton }.filter { $0.action == NSSelectorFromString("toggleHistoryPin:") }
        }
        func toggle(_ id: UUID) throws {
            guard let button = buttons().first(where: { $0.identifier?.rawValue == id.uuidString }) else {
                throw Failure(message: "Missing history pin action")
            }
            button.scrollToVisible(button.bounds)
            content.layoutSubtreeIfNeeded()
            try click(button, at: CGPoint(x: button.bounds.midX, y: button.bounds.midY))
        }
        func verifyPinStyle(_ button: NSButton, appearance: String) throws {
            guard let card = button.superview else { throw Failure(message: "Detached history pin") }
            let active = button.state == .on
            let footer = CGRect(x: 0, y: button.frame.minY - 7, width: card.bounds.width, height: button.bounds.height + 14)
            func sample() -> NSColor {
                let bitmap = card.bitmapImageRepForCachingDisplay(in: footer)!
                card.cacheDisplay(in: footer, to: bitmap)
                let x = (button.frame.minX + 3) / footer.width
                return bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide)), y: bitmap.pixelsHigh / 2)!
            }
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.enterExitEvent(with: type, location: button.convert(CGPoint(x: 14, y: 14), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, trackingNumber: 0, userData: nil)!
            }
            button.mouseExited(with: event(.mouseExited))
            let bitmap = card.bitmapImageRepForCachingDisplay(in: footer)!
            card.cacheDisplay(in: footer, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / footer.width
            let corner = bitmap.colorAt(x: Int(button.frame.minX * scale), y: Int(7 * scale))
            let idle = sample()
            try require((corner != idle) == active, "Pin selection must use a persistent rounded background only when on")
            button.mouseEntered(with: event(.mouseEntered))
            let hover = sample()
            button.highlight(true)
            let pressed = sample()
            button.highlight(false)
            button.mouseExited(with: event(.mouseExited))
            try require(hover != idle && pressed != hover && sample() == idle,
                        "History pin feedback did not return to its original state")
            let name = active ? "pinned" : "unpinned"
            try bitmap.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-footer-\(name)-\(appearance).png"))
        }
        for choice in [AppAppearancePreference.light, .dark] {
            AppLocalization.language = .simplifiedChinese
            NSApp.appearance = choice.appearance
            choose(0)
            let inactive = buttons().first { $0.identifier?.rawValue == photo.uuidString }!
            try require(inactive.toolTip == "置顶" && inactive.state == .off && inactive.image != nil
                        && inactive.image?.tiffRepresentation == NSImage(systemSymbolName: "arrow.up.to.line", accessibilityDescription: nil)?.tiffRepresentation,
                        "History pin must use the up arrow")
            try verifyPinStyle(inactive, appearance: choice.rawValue)
            try toggle(text); try toggle(photo)
            try require(store.pinnedIDs == [photo, text] && store.items.map(\.id) == original && desktopPins == 0,
                        "Pin to Top changed the original chronology or opened a desktop pin")
            let displayed = buttons()
            try require(displayed.count == 4 && displayed.prefix(2).map { $0.identifier?.rawValue } == [photo.uuidString, text.uuidString]
                        && displayed[0].toolTip == "取消置顶" && displayed[0].accessibilityLabel()?.contains("取消置顶图片") == true,
                        "Pinned cards duplicated, lost their label or did not follow pin order")
            let active = displayed[0]
            try require(active.state == .on && active.bounds.size == inactive.bounds.size
                        && active.image?.tiffRepresentation == inactive.image?.tiffRepresentation,
                        "Pinning changed the arrow glyph or button size")
            try verifyPinStyle(active, appearance: choice.rawValue)
            let rendered = content.superview ?? content
            let bitmap = rendered.bitmapImageRepForCachingDisplay(in: rendered.bounds)!
            rendered.cacheDisplay(in: rendered.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to:
                URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-pinned-\(choice.rawValue).png"))
            choose(1)
            try require(buttons().count == 1 && !clear.isEnabled, "Image-only pinned section allowed clearing")
            AppLocalization.language = .english
            choose(2)
            try require(buttons().count == 3 && buttons()[0].toolTip == "Unpin from Top"
                        && clear.isEnabled && clear.toolTip == "Clear text and keep pinned items"
                        && clear.accessibilityLabel() == clear.toolTip && clear.accessibilityHelp() == clear.toolTip,
                        "English clear scope, pin label or accessibility description is missing")
            try toggle(text); try toggle(text)
            try require(store.pinnedIDs == [text, photo], "Repinning did not move the record to the front")
            try toggle(text)
            try require(buttons().last?.identifier?.rawValue == text.uuidString
                        && !views(content).contains { $0.identifier?.rawValue == "history.group.pinned" },
                        "Unpinning lost the original position or left an empty pinned section")
            choose(1); try toggle(photo)
        }
        AppLocalization.language = .simplifiedChinese
        choose(0); try toggle(text)
        clear.performClick(nil)
        try require(store.items.map(\.id) == [text] && !clear.isEnabled && desktopPins == 0,
                    "Clear button dropped a pinned record or clicked through to the desktop")
        let remove = views(content).compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("removeItem:") }!
        try click(remove, at: CGPoint(x: remove.bounds.midX, y: remove.bounds.midY))
        try require(store.pinnedIDs.isEmpty && store.items.isEmpty, "Explicit Delete failed on the last pin")
        print("PASS: independent history pin button, ordered and filtered groups, repin, retained pins and clear hints")
    }

    @MainActor private static func filteringAndScrollers() throws {
        let calendar = Calendar.current
        var current = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12))!
        var captured = current
        let store = RecentContentStore(now: { captured })
        for day in [0, 2, 1] {
            captured = calendar.date(byAdding: .day, value: -day, to: current)!
            for index in 0..<3 { store.addText("\(day)-\(index): copied text") }
            store.addImage(fixture(), pixelScale: CGFloat(day + 1))
        }
        let initialIDs = store.items.map(\.id), initialMemory = store.memoryUsage
        var pinned: UUID?
        let history = RecentContentWindowController(store: store, now: { current }) { pinned = $0.id }
        store.onChange = { [weak history] in history?.reload() }
        defer { history.close(); AppLocalization.language = .simplifiedChinese; NSApp.appearance = nil }
        history.showWindow(nil)
        let content = history.window!.contentView!
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let filter = descendants(content).compactMap { $0 as? NSSegmentedControl }.first!
        let scroll = descendants(content).compactMap { $0 as? NSScrollView }.first!
        func cards() -> [NSView] { descendants(content).filter { $0.identifier?.rawValue.hasPrefix("history.card.") == true } }
        func groupLabels() -> [String] {
            descendants(content).compactMap { $0 as? NSTextField }
                .filter { $0.identifier?.rawValue.hasPrefix("history.group.") == true }.map(\.stringValue)
        }
        func choose(_ segment: Int) {
            filter.selectedSegment = segment; filter.sendAction(filter.action, to: filter.target)
            content.layoutSubtreeIfNeeded()
        }
        try require(filter.selectedSegment == 0 && cards().count == 12, "History must initially show all content")
        try require(groupLabels() == ["今天", "昨天", "11月2日"], "Calendar groups are not sorted newest first")
        for language in [AppLanguagePreference.simplifiedChinese, .english] {
            AppLocalization.language = language; history.reload()
            let expected = language == .english ? ["All", "Image", "Text", "Video"] : ["全部", "图片", "文本", "视频"]
            try require((0..<4).map { filter.label(forSegment: $0)! } == expected, "Type filters are not localized")
            try verifyFilterClicks(filter) { cards().count }
            for width: CGFloat in [460, 461, 600, 880, 881] {
                history.window!.setContentSize(CGSize(width: width, height: 420))
                for style in [NSScroller.Style.overlay, .legacy, .overlay] {
                    scroll.scrollerStyle = style
                    // Invoke our notification handler without letting AppKit reset
                    // the test's explicit style to this machine's preference.
                    _ = history.perform(NSSelectorFromString("scrollerStyleChanged"))
                    content.layoutSubtreeIfNeeded(); scroll.flashScrollers()
                    let count = descendants(content).first { $0.identifier?.rawValue == "history.count" }!
                    let clear = descendants(content).first { $0.identifier?.rawValue == "history.clear" }!
                    try require(abs(filter.frame.midY - clear.frame.midY) < 2 && count.frame.maxY < scroll.frame.minY,
                                "History header is misaligned or overlaps the records")
                    try require(filter.frame.maxX + 8 <= count.frame.minX || count.frame.minY >= filter.frame.maxY + 4,
                                "Narrow history header overlaps filter and count")
                    let allCards = cards(), clip = scroll.contentView
                    let cardFrames = allCards.map { $0.convert($0.bounds, to: content) }
                    let leftMargin = cardFrames.map(\.minX).min()!
                    let rightMargin = content.bounds.width - cardFrames.map(\.maxX).max()!
                    try require(abs(leftMargin - rightMargin) < 0.01 && (24...32).contains(leftMargin),
                                "\(language)/\(style)/\(width): unequal card margins \(leftMargin)/\(rightMargin)")
                    try require(width > 461 || allCards.allSatisfy { $0.frame.width >= 400 },
                                "Symmetric margins made narrow cards unreadably small")
                    let rightmost = allCards.map { $0.convert($0.bounds, to: scroll).maxX }.max()!
                    let scroller = scroll.verticalScroller!
                    try require(scroll.scrollerStyle == style && scroller.scrollerStyle == style,
                                "The requested native scroller style was not applied")
                    let trackStart = scroller.convert(scroller.bounds, to: scroll).minX
                    try require(rightmost <= trackStart - 6 && !scroll.hasHorizontalScroller,
                                "\(language)/\(style)/\(width): cards overlap the scrollbar track")
                    let uniqueColumns = Set(allCards.prefix(3).map { $0.frame.minX }).count
                    try require(uniqueColumns == (width >= 880 ? 3 : width >= 600 ? 2 : 1), "Dedicated scroller space broke responsive columns")
                    try require(filter.frame.maxX <= content.bounds.width - 18 && filter.frame.maxY < scroll.frame.minY,
                                "Narrow filter header is clipped or overlaps records")
                    for card in allCards {
                        try verifyCardFooter(card)
                        let remove = card.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == L("删除这条记录") }!
                        try require(remove.convert(remove.bounds, to: scroll).maxX < trackStart,
                                    "A delete target sits under the scroller")
                    }
                    if language == .simplifiedChinese {
                        print("INFO: history width=\(Int(width)), style=\(style == .overlay ? "overlay" : "legacy"), margins=\(leftMargin)/\(rightMargin), card=\(allCards[0].frame.width), scroller clearance=\(trackStart - rightmost)")
                    }
                    if (language == .simplifiedChinese && width == 600 || language == .english && width == 460),
                       style == .legacy {
                        scroll.autohidesScrollers = false
                        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
                        content.displayIfNeeded()
                        let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
                        content.cacheDisplay(in: content.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])!.write(to:
                            URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("history-balanced-\(language.rawValue)-legacy.png"))
                        scroll.autohidesScrollers = true
                    }
                    clip.scroll(to: CGPoint(x: 0, y: max(0, scroll.documentView!.bounds.height - clip.bounds.height)))
                    scroll.reflectScrolledClipView(clip)
                    choose(1)
                    try require(cards().count == 3 && clip.bounds.minY == 0, "Image filtering did not reset scroll position")
                    let countLabel = descendants(content).compactMap { $0 as? NSTextField }
                        .first { $0.identifier?.rawValue == "history.count" }!
                    try require(countLabel.stringValue == LF("共 %d 条", 3), "Image count does not follow the active tab")
                    choose(2)
                    try require(cards().count == 9 && groupLabels().count == 3, "Text filtering removed or duplicated date groups")
                    try require(countLabel.stringValue == LF("共 %d 条", 9), "Text count does not follow the active tab")
                    choose(0)
                }
            }
        }
        try require(store.items.map(\.id) == initialIDs && store.memoryUsage == initialMemory && store.limit == 55,
                    "Filtering changed the original order, memory budget or retention")
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        try require(content.needsLayout, "System scroller-style notification did not invalidate the layout")
        content.layoutSubtreeIfNeeded()
        AppLocalization.language = .simplifiedChinese; history.reload(); choose(1)
        let imageID = store.items.first { if case .image = $0.content { return true }; return false }!.id
        let buttons = cards().flatMap(\.subviews).compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue == imageID.uuidString }
        buttons.first { $0.toolTip == L("贴出这条记录") }!.performClick(nil)
        try require(pinned == imageID, "A filtered card pinned a different item")
        buttons.first { $0.toolTip == L("删除这条记录") }!.performClick(nil)
        try require(cards().count == 2 && store.items.count == 11 && filter.selectedSegment == 1,
                    "Deleting a filtered item changed filter or removed another type")
        current = calendar.date(byAdding: .day, value: 1, to: current)!
        _ = history.perform(NSSelectorFromString("timeContextChanged"))
        try require(!groupLabels().contains("今天") && filter.selectedSegment == 1,
                    "Midnight failed to regroup the active filter")
        let clear = descendants(content).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "history.clear" }!
        let textIDs = store.items.filter(RecentContentStore.Filter.text.includes).map(\.id)
        try require(clear.title == "清空" && clear.isEnabled && clear.toolTip == "清空图片记录，保留置顶记录",
                    "Clear button does not describe its current tab scope")
        clear.performClick(nil)
        try require(store.items.map(\.id) == textIDs && filter.selectedSegment == 1,
                    "Clearing images changed text records or switched the tab")
        try require(cards().isEmpty && groupLabels().isEmpty && !store.items.isEmpty
                    && descendants(content).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "没有这类剪贴记录" },
                    "An empty filter shows stale cards or empty date groups")
        try require(!clear.isEnabled, "An empty filter still permits clearing other categories")
        clear.performClick(nil)
        try require(store.items.map(\.id) == textIDs, "An empty tab's Clear button removed another category")
        store.addImage(fixture(), pixelScale: 2)
        let remainingImage = store.items.first { RecentContentStore.Filter.images.includes($0) }!.id
        choose(2)
        try require(clear.isEnabled && clear.toolTip == "清空文本记录，保留置顶记录", "Text tab has the wrong clear scope")
        clear.performClick(nil)
        try require(store.items.map(\.id) == [remainingImage] && !clear.isEnabled,
                    "Clearing text removed its image or left the empty tab enabled")
        choose(0)
        try require(clear.isEnabled && clear.toolTip == "清空所有分类的记录，保留置顶记录", "All tab did not restore full clear scope")
        clear.performClick(nil)
        try require(store.items.isEmpty && store.memoryUsage == 0, "All tab failed to clear every category")
        print("PASS: local dated groups and type filters preserve history; symmetric margins and clear overlay/legacy tracks at 460/461/600/880/881 widths in both languages")
    }

}
