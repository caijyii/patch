// Concatenated with product ImageTools.swift. Public fixture pixels and no posted input.
import Darwin

private struct PinUIFailure: Error, CustomStringConvertible { let description: String }

extension ImageToolsPinController {
    fileprivate var nativeSelected: Bool { selected && surface.selected }
    fileprivate var nativeHUD: NSPanel? { hud }
    fileprivate var nativeDragView: NSView? { imageView }
    fileprivate var nativeButtons: [NSButton] { toolbar.rows.flatMap { $0 }.compactMap { $0 as? NSButton } }
    fileprivate var nativeOutline: NSView { selectionOutline }
    fileprivate var nativeWholeImageFrame: CGRect? { imageFrame }
    fileprivate var nativeImageContentFrame: CGRect? {
        imageView.map { surface.convert($0.imageRect, from: $0) }
    }
    fileprivate var nativeViewportFrame: CGRect {
        if let imageView { return surface.convert(imageView.imageRect, from: imageView).intersection(surface.bounds) }
        return textView.map { surface.convert($0.bounds, from: $0).intersection(surface.bounds) } ?? .zero
    }
    fileprivate var nativeSelectionRect: CGRect {
        surface.convert(selectionOutline.selectionRect ?? selectionOutline.bounds, from: selectionOutline)
    }
    fileprivate var nativeTextView: NSTextView? { textView }
    fileprivate var nativeCanvas: ImageToolsCanvas? { inlineEditor?.canvas }
    fileprivate func nativeSelect() { selectPin() }
}

extension ImageToolsOCRController {
    fileprivate func nativeCopyAndClose() { copyText() }
}

@main private struct PinUIVerification {
    @MainActor static func main() {
        // macOS may offer to reopen a test app without its command-line fixture path.
        // Return before creating windows in that case, and fail normally on timeout.
        guard CommandLine.arguments.count == 2 else { return }
        if CommandLine.arguments[1] == "--focus-host" {
            runFocusHost()
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
            fputs("FAIL: pin UI verification timed out\n", stderr)
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in await verifyAll() }
        app.run()
    }
    @MainActor private static func runFocusHost() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { exit(0) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 240, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Patch temporary focus check"
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenNone]
        window.isReleasedWhenClosed = false
        DispatchQueue.main.async {
            window.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
        }
        app.run()
    }
    @MainActor private static func verifyAll() async {
        var failures = 0
        var passed = 0
        var skipped = 0
        func check(_ name: String, _ body: @MainActor () async throws -> Void) async {
            do { try await body(); passed += 1; print("PASS: \(name)") }
            catch { failures += 1; print("FAIL: \(name): \(error)") }
            fflush(stdout)
        }
        @MainActor func hoverEvent(_ type: NSEvent.EventType, in panel: NSWindow, at location: NSPoint = .zero) -> NSEvent {
            NSEvent.enterExitEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                   windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                                   trackingNumber: 0, userData: nil)!
        }
        let store = PreferencesStore(storage: MemoryPreferencesStorage())
        let source = whitePinFixture()
        // Keep pixel probes on integral coordinates and the actual pointer away from synthetic hover events.
        let screen = NSScreen.main!.visibleFrame
        let left = NSEvent.mouseLocation.x > screen.midX
        let anchor = CGPoint(x: round(left ? screen.minX + 32 : screen.maxX - 410), y: round(screen.midY))
        let first = ImageToolsPinController(image: source, preferences: store, anchor: anchor)
        let second = ImageToolsPinController(image: source, preferences: store, anchor: anchor)
        let text = ImageToolsPinController(text: "公开焦点测试", preferences: store, anchor: anchor)
        var copied = false
        let ocr = ImageToolsOCRController(writeClipboard: { text in copied = text == "公开测试文字"; return copied })
        defer { first.close(); second.close(); text.close(); ocr.close() }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard let firstWindow = first.window, let secondWindow = second.window, let ocrWindow = ocr.window else { exit(1) }
        await check("pins and their HUD explicitly join other applications' fullscreen Spaces without activation") {
            for pin in [first, second, text] {
                guard let window = pin.window, let hud = pin.nativeHUD else {
                    throw PinUIFailure(description: "Missing pin or HUD")
                }
                for panel in [window, hud] {
                    try require(panel.styleMask.contains(.nonactivatingPanel), "Panel activates the application")
                    try require(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]),
                                "Panel cannot explicitly join other applications' fullscreen Spaces")
                    try require((panel as? NSPanel)?.hidesOnDeactivate == false, "Panel hides when the application deactivates")
                }
            }
            try require(ImageToolsCanvas(image: source).needsPanelToBecomeKey, "Annotation canvas cannot request nonactivating key focus")
        }
        await check("hover brings the pin, toolbar and hints forward, preserves focus and restores the stack") {
            guard let textWindow = text.window, let textHUD = text.nativeHUD else { throw PinUIFailure(description: "Missing hover fixture") }
            textWindow.orderFrontRegardless()
            let previousFrame = secondWindow.frame
            defer {
                textWindow.orderOut(nil); secondWindow.orderOut(nil)
                secondWindow.setFrame(previousFrame, display: false)
            }
            // Put another pin above the text pin, covering the toolbar's intended position.
            secondWindow.setFrameOrigin(CGPoint(x: textHUD.frame.midX - 30, y: textHUD.frame.midY - 30))
            secondWindow.orderFrontRegardless()
            await settle()
            let initialKey = NSApp.keyWindow
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            @MainActor func inFront(_ front: NSWindow, of back: NSWindow) -> Bool {
                let numbers = NSWindow.windowNumbers(options: [])?.map { $0.intValue } ?? []
                guard let f = numbers.firstIndex(of: front.windowNumber),
                      let b = numbers.firstIndex(of: back.windowNumber) else { return false }
                return f < b
            }
            try require(inFront(secondWindow, of: textWindow), "Fixture pin must start above the hover target")
            text.mouseEntered(with: hoverEvent(.mouseEntered, in: textWindow))
            try require(inFront(textHUD, of: textWindow) && inFront(textWindow, of: secondWindow)
                        && !text.nativeSelected, "Hover must bring the whole pin forward without selecting it")
            guard let body = text.nativeTextView, let bodyHelp = body.patchHoverHint else {
                throw PinUIFailure(description: "Missing text pin gesture hint")
            }
            ActionHoverHint.shared.schedule(for: body, text: bodyHelp, immediately: true)
            guard let bodyHint = textWindow.childWindows?.first(where: { $0.contentView?.identifier?.rawValue == "patch.action-hint" }) else {
                throw PinUIFailure(description: "Missing visible body hint")
            }
            try require(inFront(bodyHint, of: secondWindow) && !bodyHint.frame.intersects(textHUD.frame),
                        "The body hint must clear both the other pin and its own toolbar")
            ActionHoverHint.shared.dismiss(for: body)
            text.mouseExited(with: hoverEvent(.mouseExited, in: textWindow))
            let gap = NSPoint(x: textWindow.frame.midX, y: (textWindow.frame.minY + textHUD.frame.maxY) / 2)
            let gapLocation = secondWindow.convertPoint(fromScreen: gap)
            second.mouseEntered(with: hoverEvent(.mouseEntered, in: secondWindow, at: gapLocation))
            try require(inFront(textWindow, of: secondWindow), "The pin under the toolbar gap intercepted the crossing")
            second.mouseExited(with: hoverEvent(.mouseExited, in: secondWindow, at: gapLocation))
            text.mouseEntered(with: hoverEvent(.mouseEntered, in: textHUD))
            guard let paste = text.nativeButtons.first(where: { $0.title == "复制并粘贴" }) else {
                throw PinUIFailure(description: "Missing Copy and Paste button")
            }
            try require(paste.imagePosition == .imageOnly && paste.image != nil, "Paste must remain an icon-only action")
            paste.mouseEntered(with: hoverEvent(.mouseEntered, in: textHUD))
            try await Task.sleep(nanoseconds: 450_000_000)
            let hint = textHUD.childWindows?.first { $0.contentView?.identifier?.rawValue == "pin.action-hint" }
            let label = hint?.contentView?.subviews.compactMap { $0 as? NSTextField }.first
            try require(label?.stringValue == L("复制并粘贴到当前输入位置") && hint?.isVisible == true
                        && hint.map { inFront($0, of: textHUD) } == true && inFront(textWindow, of: secondWindow)
                        && hint?.ignoresMouseEvents == true && NSApp.keyWindow === initialKey && NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmost,
                        "The hover hint must explain the paste destination without taking focus")
            paste.mouseExited(with: hoverEvent(.mouseExited, in: textHUD))
            try require(hint?.isVisible == false, "The paste hint remained visible after pointer exit")
            text.mouseExited(with: hoverEvent(.mouseExited, in: textHUD))
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(inFront(secondWindow, of: textWindow) && !textHUD.isVisible,
                        "Leaving the toolbar must restore the previous pin order")
        }
        await check("three unselected pins keep a single hover owner at the same overlapping point") {
            let pins = (0..<3).map { _ in ImageToolsPinController(image: source, preferences: store, anchor: anchor) }
            defer { pins.forEach { $0.close() } }
            let windows = pins.map { $0.window! }
            for (index, window) in windows.enumerated() {
                window.setFrameOrigin(anchor + CGSize(width: 36 * index, height: -100))
                window.orderFrontRegardless()
            }
            await settle()
            let overlap = CGPoint(x: anchor.x + 120, y: anchor.y)
            try require(windows.allSatisfy { $0.frame.contains(overlap) } && pins.allSatisfy { !$0.nativeSelected },
                        "Expected three overlapping pins without selection")
            @MainActor func order() -> [Int] {
                ImageToolsPinController.orderedPinWindows.compactMap { windows.firstIndex(of: $0) }
            }
            @MainActor func enter(_ index: Int, at point: CGPoint) {
                let window = windows[index]
                pins[index].mouseEntered(with: hoverEvent(.mouseEntered, in: window, at: window.convertPoint(fromScreen: point)))
            }
            let original = [2, 1, 0]
            try require(order() == original, "Unstable initial stack")
            // Deliver overlapping tracking callbacks in different orders, without moving the pointer.
            var trace: [[Int]] = []
            for index in [1, 2, 0, 1, 2] {
                enter(index, at: overlap)
                trace.append(order())
            }
            try require(trace.allSatisfy { $0 == original }, "Covered pins changed the order at a fixed point: \(trace)")
            try require(pins.map { $0.nativeHUD?.isVisible } == [false, false, true], "Only the top toolbar should appear")
            guard let body = pins[2].nativeDragView, let covered = pins[1].nativeDragView,
                  let tracker = covered.trackingAreas.compactMap(\.owner).first(where: {
                      String(describing: type(of: $0)).contains("HoverHintTracking")
                  }) as? NSObject else { throw PinUIFailure(description: "Missing overlapping hint fixture") }
            ActionHoverHint.shared.schedule(for: body, text: body.patchHoverHint!, atWindowPoint: windows[2].convertPoint(fromScreen: overlap))
            let stale = hoverEvent(.mouseEntered, in: windows[1], at: windows[1].convertPoint(fromScreen: overlap))
            _ = tracker.perform(NSSelectorFromString("mouseEntered:"), with: stale)
            try require(ActionHoverHint.shared.isActive(for: body), "A covered pin replaced the visible pin's gesture hint")
            let exposed = CGPoint(x: anchor.x + 15, y: anchor.y)
            pins[2].mouseExited(with: hoverEvent(.mouseExited, in: windows[2], at: windows[2].convertPoint(fromScreen: exposed)))
            enter(0, at: exposed)
            try require(order() == [0, 2, 1], "Exposed back pin did not come forward")
            for index in [1, 2, 1] { enter(index, at: overlap) }
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(order() == [0, 2, 1] && pins.map { $0.nativeHUD?.isVisible } == [true, false, false]
                        && pins.allSatisfy { !$0.nativeSelected }, "Covered pins displaced the temporarily raised pin")
            pins[0].mouseExited(with: hoverEvent(.mouseExited, in: windows[0], at: NSPoint(x: -20, y: 30)))
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(order() == original && pins.allSatisfy { $0.nativeHUD?.isVisible == false },
                        "Leaving the overlap did not restore the stack and hide all toolbars")
        }
        await check("transparent parts of a pin leave the underlying hover target exposed") {
            let cutout = ImageToolsPinController(image: whitePinFixture(transparentTop: true), preferences: store, anchor: anchor)
            defer { cutout.close(); firstWindow.orderOut(nil) }
            firstWindow.orderFrontRegardless()
            cutout.window!.orderFrontRegardless()
            let clear = NSPoint(x: 120, y: 140)
            let filled = NSPoint(x: 120, y: 40)
            cutout.mouseEntered(with: hoverEvent(.mouseEntered, in: cutout.window!, at: clear))
            try require(cutout.nativeHUD?.isVisible == false, "Transparent pixels claimed the hover")
            first.mouseEntered(with: hoverEvent(.mouseEntered, in: firstWindow, at: filled))
            try require(first.nativeHUD?.isVisible == false, "Opaque pixels exposed a covered pin")
            first.mouseEntered(with: hoverEvent(.mouseEntered, in: firstWindow, at: clear))
            try require(first.nativeHUD?.isVisible == true, "Transparent pixels blocked the visible pin")
        }
        firstWindow.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        firstWindow.makeKey()
        for _ in 0..<20 {
            await settle()
            if NSApp.isActive && firstWindow.isKeyWindow && first.nativeHUD?.isVisible == true { break }
        }
        if !NSApp.isActive || !firstWindow.isKeyWindow {
            skipped += 1
            print("SKIP: native key transitions are unavailable in the current desktop session")
        } else {
            await check("visible selected pin shows a nonactivating toolbar with working actions") {
                try require(first.nativeSelected && first.nativeHUD?.isVisible == true, "Selected pin has no visible HUD")
                guard let hud = first.nativeHUD else { throw PinUIFailure(description: "Missing HUD") }
                try require(!hud.canBecomeKey && !hud.canBecomeMain && hud.styleMask.contains(.nonactivatingPanel), "HUD steals key-window focus")
                try require(first.nativeButtons.map(\.title) == ["标注", "提取文字", "复制图片", "复制并粘贴", "保存 PNG", "关闭贴图"], "Unexpected selected-pin action set")
                var received = false
                first.onOCR = { _ in received = true }
                first.nativeButtons.first(where: { $0.title == "提取文字" })?.performClick(nil)
                await settle()
                try require(received && firstWindow.isKeyWindow && first.nativeHUD?.isVisible == true, "HUD action loses selection or does not invoke OCR")
            }
            await check("selected image renders an inner highlight without covering its viewport or mouse targets") {
                guard let content = firstWindow.contentView, let imageRect = first.nativeImageContentFrame,
                      let whole = first.nativeWholeImageFrame else { throw PinUIFailure(description: "Missing image content") }
                let desktop = NSScreen.screens.map(\.visibleFrame).reduce(CGRect.null) { $0.union($1) }
                let framedImage = whole.insetBy(dx: -1, dy: -1)
                try require(first.nativeSelectionRect == imageRect && first.nativeViewportFrame == imageRect
                            && content.bounds.contains(imageRect)
                            && imageRect.size == CGSize(width: source.width, height: source.height)
                            && imageRect.offsetBy(dx: firstWindow.frame.minX, dy: firstWindow.frame.minY) == whole
                            && firstWindow.frame == framedImage.intersection(desktop).integral
                            && firstWindow.frame.contains(framedImage) && firstWindow.hasShadow,
                            "Pin presentation changed the image viewport or lost its shadow")
                for point in [CGPoint(x: 0.75, y: first.nativeOutline.bounds.midY),
                              CGPoint(x: first.nativeOutline.bounds.midX, y: first.nativeOutline.bounds.midY),
                              CGPoint(x: first.nativeOutline.bounds.maxX - 0.75, y: first.nativeOutline.bounds.midY)] {
                    try require(first.nativeOutline.hitTest(point) == nil, "Selection outline intercepts image interaction")
                }
                try verifyOutlinePixels(first, selected: true,
                                        output: output.appendingPathComponent("pin-native-selected.png"))
            }
            await check("actual key-window changes select one pin and hide the previous toolbar") {
                secondWindow.setFrameOrigin(firstWindow.frame.origin + CGSize(width: 90, height: 60))
                secondWindow.makeKeyAndOrderFront(nil)
                await settle(); await settle()
                try require(secondWindow.isKeyWindow && second.nativeSelected && second.nativeHUD?.isVisible == true,
                            "Second pin cannot become selected")
                try require(!first.nativeSelected && first.nativeHUD?.isVisible == false, "Previous pin remains selected")
                try verifyOutlinePixels(first, selected: false,
                                        output: output.appendingPathComponent("pin-native-deselected.png"))
                try verifyOutlinePixels(second, selected: true, output: nil)
            }
            await check("mouse event movement updates the visible pin and keeps its toolbar attached") {
                firstWindow.makeKeyAndOrderFront(nil)
                await settle()
                guard let view = first.nativeDragView, let beforeHUD = first.nativeHUD?.frame else {
                    throw PinUIFailure(description: "Missing selected image or toolbar")
                }
                let before = firstWindow.frame
                let anchor = firstWindow.convertPoint(toScreen: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
                for (type, point) in [(NSEvent.EventType.leftMouseDown, anchor), (.leftMouseDragged, anchor + CGSize(width: 24, height: 18)), (.leftMouseUp, anchor + CGSize(width: 24, height: 18))] {
                    let event = NSEvent.mouseEvent(with: type, location: firstWindow.convertPoint(fromScreen: point), modifierFlags: [],
                        timestamp: 0, windowNumber: firstWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    switch type {
                    case .leftMouseDown: view.mouseDown(with: event)
                    case .leftMouseDragged: view.mouseDragged(with: event)
                    default: view.mouseUp(with: event)
                    }
                }
                await settle()
                try require(abs(firstWindow.frame.minX - before.minX - 24) < 1 && abs(firstWindow.frame.minY - before.minY - 18) < 1,
                            "Image drag did not move the actual window")
                try require(first.nativeHUD?.frame != beforeHUD && first.nativeHUD?.isVisible == true, "Toolbar did not follow the moved pin")
            }
            await check("hiding and restoring a pin does not retain selection, highlight or toolbar") {
                firstWindow.orderOut(nil)
                await settle(); await settle()
                try require(!firstWindow.isVisible && !first.nativeSelected && first.nativeHUD?.isVisible == false,
                            "Hidden pin retains selection or its floating toolbar")
                secondWindow.makeKeyAndOrderFront(nil)
                await settle()
                firstWindow.orderFrontRegardless()
                await settle(); await settle()
                try require(firstWindow.isVisible && !firstWindow.isKeyWindow && !first.nativeSelected
                            && first.nativeHUD?.isVisible == false,
                            "Restoring an inactive pin revived its selection or floating toolbar")
                try verifyOutlinePixels(first, selected: false,
                                        output: output.appendingPathComponent("pin-native-restored-idle.png"))
            }
            await check("quick focus cancellation and reselection keeps the new highlight after the old fade completes") {
                firstWindow.makeKeyAndOrderFront(nil)
                await settle()
                secondWindow.makeKeyAndOrderFront(nil)
                await settle()
                try require(!first.nativeSelected && second.nativeSelected, "Quick focus change did not deselect the first pin")
                firstWindow.makeKeyAndOrderFront(nil)
                await settle(); await settle(); await settle()
                try require(firstWindow.isKeyWindow && first.nativeSelected && !second.nativeSelected
                            && first.nativeHUD?.isVisible == true,
                            "Quick reselection lost the current pin's focus or toolbar")
                try verifyOutlinePixels(first, selected: true,
                                        output: output.appendingPathComponent("pin-native-reselected.png"))
                try verifyOutlinePixels(second, selected: false, output: nil)
            }
        }
        await check("text and annotation preserve foreground; image clicks activate for pinch") {
            NSApp.setActivationPolicy(.regular)
            let host = Process()
            host.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            host.arguments = ["--focus-host"]
            try host.run()
            defer { if host.isRunning { host.terminate() } }
            for _ in 0..<40 {
                await settle()
                if !NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier { break }
            }
            try require(!NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier,
                        "Temporary ordinary window did not become the active app")
            guard let textWindow = text.window, let textView = text.nativeTextView else {
                throw PinUIFailure(description: "Missing text pin")
            }
            textWindow.orderFrontRegardless()
            guard let textHUD = text.nativeHUD else { throw PinUIFailure(description: "Missing text HUD") }
            text.mouseEntered(with: hoverEvent(.mouseEntered, in: textWindow))
            try require(textHUD.isVisible && !textWindow.isKeyWindow && hostRemainsFrontmost(),
                        "Hover must show actions while leaving the host's keyboard focus alone")
            text.mouseExited(with: hoverEvent(.mouseExited, in: textWindow))
            text.mouseEntered(with: hoverEvent(.mouseEntered, in: textHUD))
            try await Task.sleep(nanoseconds: 350_000_000)
            try require(textHUD.isVisible && !textHUD.isKeyWindow, "Crossing to the toolbar lost hover or focus")
            text.mouseExited(with: hoverEvent(.mouseExited, in: textHUD))
            try await Task.sleep(nanoseconds: 350_000_000)
            try require(!textHUD.isVisible && hostRemainsFrontmost(), "Leaving hover: toolbar visible \(textHUD.isVisible), host frontmost \(hostRemainsFrontmost())")
            text.focusTextIfNeeded()
            await settle(); await settle()
            // NSApplication can report local activation when its nonactivating
            // panel takes key focus. Verify the system's frontmost app by PID.
            func hostRemainsFrontmost() -> Bool {
                !NSRunningApplication.current.isActive
                    && NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier
                    && NSRunningApplication(processIdentifier: host.processIdentifier)?.isActive == true
            }
            print("INFO: inactive text focus: AppKitActive=\(NSApp.isActive), runningAppActive=\(NSRunningApplication.current.isActive), key=\(textWindow.isKeyWindow), textResponder=\(textWindow.firstResponder === textView), selected=\(text.nativeSelected), HUD=\(text.nativeHUD?.isVisible == true), hostFrontmost=\(hostRemainsFrontmost())")
            try require(hostRemainsFrontmost() && textWindow.isKeyWindow && textWindow.firstResponder === textView
                        && text.nativeSelected && text.nativeHUD?.isVisible == true,
                        "Text focus activates the app, loses the responder, or hides its toolbar")
            text.nativeButtons.first(where: { $0.title == "编辑文字" })?.performClick(nil)
            try require(textView.isEditable && textView.isSelectable, "Text edit action does not enable input")
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            textView.insertText(" OK", replacementRange: NSRange(location: NSNotFound, length: 0))
            try require(textView.string == "公开焦点测试 OK", "Text input does not reach the pin")
            first.nativeSelect()
            await settle()
            try require(hostRemainsFrontmost() && firstWindow.isKeyWindow && first.nativeHUD?.isVisible == true
                        && text.nativeHUD?.isVisible == false,
                        "Programmatic image focus activates the app or leaves the previous toolbar visible")
            try require(!textView.isEditable && textView.string == "公开焦点测试 OK",
                        "Leaving the text pin must preserve edits and exit editing")
            first.nativeButtons.first(where: { $0.title == "标注" })?.performClick(nil)
            await settle(); await settle()
            guard let canvas = first.nativeCanvas else { throw PinUIFailure(description: "Annotation did not open") }
            try require(hostRemainsFrontmost() && firstWindow.isKeyWindow && firstWindow.firstResponder === canvas,
                        "Inline annotation cannot take focus without activating the app")
            text.focusTextIfNeeded()
            await settle()
            first.nativeSelect()
            await settle()
            try require(hostRemainsFrontmost() && firstWindow.isKeyWindow && firstWindow.firstResponder === canvas,
                        "Inline annotation cannot regain nonactivating key focus")
            let clicked = ImageToolsPinController(image: source, pixelScale: 2)
            defer { clicked.close() }
            guard let clickedWindow = clicked.window, let imageView = clicked.nativeDragView else {
                throw PinUIFailure(description: "Missing click-activation fixture")
            }
            clickedWindow.orderFrontRegardless()
            await settle()
            try require(hostRemainsFrontmost(), "Showing an image pin unexpectedly activates Patch")
            let location = imageView.convert(CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: clickedWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { imageView.mouseDown(with: event) } else { imageView.mouseUp(with: event) }
            }
            for _ in 0..<40 {
                await settle()
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { break }
            }
            try require(NSRunningApplication.current.isActive
                        && NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                        && clickedWindow.isKeyWindow && clicked.nativeSelected,
                        "Clicking an image pin must activate Patch for native pinch events")

        }
        ocr.complete("公开测试文字")
        ocrWindow.makeKeyAndOrderFront(nil)
        await settle()
        await check("OCR uses the native fullscreen window configuration and copy closes after success") {
            try require(ocrWindow.styleMask.contains(.miniaturizable) && ocrWindow.styleMask.contains(.resizable)
                        && ocrWindow.collectionBehavior.contains(.fullScreenPrimary), "OCR window is still configured for zoom only")
            guard let button = ocrWindow.standardWindowButton(.zoomButton) else { throw PinUIFailure(description: "Missing native green control") }
            try require(button.isEnabled, "Native fullscreen control is disabled")
            let subrole = button.accessibilitySubrole()?.rawValue
            print("INFO: own OCR green control subrole=\(subrole ?? "unavailable"), label=\(button.accessibilityLabel() ?? "unavailable")")
            if let subrole { try require(subrole == "AXFullScreenButton", "Native green control still exposes the zoom role") }
            if let frame = ocrWindow.contentView?.superview,
               let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                frame.cacheDisplay(in: frame.bounds, to: bitmap)
                if let data = bitmap.representation(using: .png, properties: [:]) {
                    try data.write(to: output.appendingPathComponent("ocr-native-window-preview.png"), options: .atomic)
                }
            }
            ocr.nativeCopyAndClose()
            try require(copied && !ocrWindow.isVisible, "Copy success did not close OCR")
        }
        await check("image and text gesture hints stay near the pointer and clear of the visible hover toolbar") {
            let bottom = NSPoint(x: anchor.x, y: screen.minY + 1)
            let fixtures = [ImageToolsPinController(text: "贴图提示", preferences: store, anchor: anchor),
                            ImageToolsPinController(image: source, preferences: store, anchor: anchor),
                            ImageToolsPinController(text: "屏幕边缘", preferences: store, anchor: bottom)]
            defer { fixtures.forEach { $0.close() } }
            for pin in fixtures {
                guard let window = pin.window, let hud = pin.nativeHUD,
                      let body = pin.nativeDragView ?? pin.nativeTextView,
                      let tracker = body.trackingAreas.compactMap(\.owner).first(where: {
                          String(describing: type(of: $0)).contains("HoverHintTracking")
                      }) as? NSObject else { throw PinUIFailure(description: "Missing body hint tracking") }
                window.orderFrontRegardless()
                defer { window.orderOut(nil) }
                await settle()
                let location = NSPoint(x: window.frame.width / 2, y: window.frame.minY <= screen.minY + 1 ? window.frame.height / 2 : 6)
                let enter = hoverEvent(.mouseEntered, in: window, at: location)
                pin.mouseEntered(with: enter)
                let exit = hoverEvent(.mouseExited, in: window, at: location)
                _ = tracker.perform(NSSelectorFromString("mouseExited:"), with: exit)
                _ = tracker.perform(NSSelectorFromString("mouseEntered:"), with: enter)
                try require(ActionHoverHint.shared.isActive(for: body), "Pointer entry did not schedule the gesture hint")
                // Check geometry in this event turn, before unrelated desktop focus changes.
                // The shared hint's hover delay is exercised by the toolbar and history checks.
                ActionHoverHint.shared.schedule(for: body, text: body.patchHoverHint!, immediately: true)
                guard let hint = window.childWindows?.first(where: { $0.contentView?.identifier?.rawValue == "patch.action-hint" }) else {
                    throw PinUIFailure(description: "Missing gesture hint for \(body.patchHoverHint ?? "")")
                }
                let cursor = window.convertPoint(toScreen: location)
                try require(hud.isVisible && hint.isVisible && screen.contains(hint.frame) && !hud.frame.intersects(hint.frame)
                            && hint.frame.insetBy(dx: -24, dy: -24).contains(cursor),
                            "Gesture hint \(hint.frame) for cursor \(cursor) overlaps or is displaced from toolbar \(hud.frame)")
                _ = tracker.perform(NSSelectorFromString("mouseExited:"), with: exit)
                pin.mouseExited(with: exit)
            }
        }
        await check("switching hover restores overlapping pins, and a body click keeps the new order") {
            let back = ImageToolsPinController(text: "底层", preferences: store, anchor: anchor)
            let middle = ImageToolsPinController(image: source, preferences: store, anchor: anchor, batchIndex: 1)
            let front = ImageToolsPinController(image: source, preferences: store, anchor: anchor, batchIndex: 2)
            defer { back.close(); middle.close(); front.close() }
            let windows = [back.window!, middle.window!, front.window!]
            let ids = windows.map(\.windowNumber)
            @MainActor func order() -> [Int] {
                (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue).filter(ids.contains)
            }
            // Keep the left strip of each pin exposed on either side of the display.
            for (index, window) in windows.enumerated() {
                window.setFrameOrigin(anchor + CGSize(width: 36 * index, height: -100))
                window.orderFrontRegardless()
            }
            let original = Array(ids.reversed())
            try require(order() == original, "Missing three-pin stack")
            back.mouseEntered(with: hoverEvent(.mouseEntered, in: windows[0]))
            back.mouseExited(with: hoverEvent(.mouseExited, in: windows[0]))
            middle.mouseEntered(with: hoverEvent(.mouseEntered, in: windows[1], at: NSPoint(x: 12, y: 100)))
            try require(order() == [ids[1], ids[2], ids[0]], "Switching hover saved an already promoted order")
            var receivedOCR = false
            middle.onOCR = { _ in receivedOCR = true }
            middle.nativeButtons.first { $0.title == "提取文字" }?.performClick(nil)
            try require(receivedOCR, "The temporarily raised toolbar did not receive its action")
            middle.mouseExited(with: hoverEvent(.mouseExited, in: windows[1]))
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(order() == original, "The previous pin order was lost during a rapid hover switch")
            back.mouseEntered(with: hoverEvent(.mouseEntered, in: windows[0]))
            windows[1].orderOut(nil)
            back.mouseExited(with: hoverEvent(.mouseExited, in: windows[0]))
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(order() == [ids[2], ids[0]], "Hiding a neighbour prevented restoration")
            back.mouseEntered(with: hoverEvent(.mouseEntered, in: windows[0]))
            let body = back.nativeTextView!
            let location = body.convert(NSPoint(x: 10, y: 10), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let click = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: windows[0].windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { body.mouseDown(with: click) } else { body.mouseUp(with: click) }
            }
            try require(back.nativeSelected, "Clicking the body must select the pin")
            back.mouseExited(with: hoverEvent(.mouseExited, in: windows[0]))
            try await Task.sleep(nanoseconds: 320_000_000)
            try require(order() == [ids[0], ids[2]],
                        "The clicked pin lost its order after exit: expected \([ids[0], ids[2]]), got \(order())")
        }
        first.close(); second.close(); text.close(); ocr.close()
        print("COMPLETE: pin native UI verification: \(passed) PASS, \(skipped) SKIP, \(failures) FAIL")
        exit(failures == 0 ? 0 : 1)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw PinUIFailure(description: message) }
    }
    private static func whitePinFixture(transparentTop: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: 260, height: 180, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 260, height: transparentTop ? 90 : 180))
        return context.makeImage()!
    }
    @MainActor private static func verifyOutlinePixels(_ pin: ImageToolsPinController, selected: Bool, output: URL?) throws {
        guard let content = pin.window?.contentView, let imageRect = pin.nativeImageContentFrame else {
            throw PinUIFailure(description: "Missing pin content")
        }
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            throw PinUIFailure(description: "Cannot allocate native pin preview")
        }
        content.cacheDisplay(in: content.bounds, to: bitmap)
        if let output, let png = bitmap.representation(using: .png, properties: [:]) {
            try png.write(to: output, options: .atomic)
        }
        func pixel(_ point: CGPoint) throws -> NSColor {
            let x = Int(point.x / content.bounds.width * CGFloat(bitmap.pixelsWide))
            let bitmapY = content.isFlipped ? point.y : content.bounds.maxY - point.y
            let y = Int(bitmapY / content.bounds.height * CGFloat(bitmap.pixelsHigh))
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                throw PinUIFailure(description: "Cannot inspect native pin preview pixels: sample=\(point) pixel=(\(x),\(y)) bitmap=\(bitmap.pixelsWide)x\(bitmap.pixelsHigh) bounds=\(content.bounds) image=\(imageRect)")
            }
            return color
        }
        let viewport = imageRect
        for point in [CGPoint(x: viewport.minX + 0.75, y: viewport.midY),
                      CGPoint(x: viewport.maxX - 0.75, y: viewport.midY),
                      CGPoint(x: viewport.midX, y: viewport.minY + 0.75),
                      CGPoint(x: viewport.midX, y: viewport.maxY - 0.75)] {
            let color = try pixel(point)
            if selected {
                try require(color.alphaComponent > 0.99 && color.redComponent < 0.8
                            && color.blueComponent > color.redComponent + 0.05,
                            "Selected pin has no visible blue-gray highlight at \(point)")
            } else {
                try require(color.alphaComponent > 0.99 && color.redComponent > 0.98
                            && color.greenComponent > 0.98 && color.blueComponent > 0.98,
                            "Inactive pin retains a highlight at \(point)")
            }
        }
        let center = try pixel(CGPoint(x: viewport.midX, y: viewport.midY))
        try require(center.redComponent > 0.98 && center.greenComponent > 0.98 && center.blueComponent > 0.98,
                    "Selection decoration covers the image interior")
    }
    private static func settle() async { try? await Task.sleep(nanoseconds: 80_000_000) }
}

private func + (point: CGPoint, delta: CGSize) -> CGPoint { CGPoint(x: point.x + delta.width, y: point.y + delta.height) }
