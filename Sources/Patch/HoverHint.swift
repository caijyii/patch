// SPDX-FileCopyrightText: 2026 caijyii
// SPDX-License-Identifier: MIT

import AppKit

/// A detached pin toolbar can receive mouse input while another app owns the keyboard.
protocol PinActionHintWindow: AnyObject {}

@MainActor
protocol HoverHintObstacleProviding: AnyObject {
    var hoverHintObstacle: NSWindow? { get }
    func allowsHoverHint(atWindowPoint point: NSPoint) -> Bool
}

@MainActor
final class ActionHoverHint {
    static let shared = ActionHoverHint()
    private weak var anchor: NSView?
    private var pending: DispatchWorkItem?
    private var panel: NSPanel?
    private var clickMonitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    private var attachment: NSKeyValueObservation?
    private var locationInWindow = NSPoint.zero

    func isActive(for view: NSView) -> Bool { anchor === view }

    func schedule(for view: NSView, text: String, scope: String = "patch", atWindowPoint point: NSPoint? = nil,
                  immediately: Bool = false) {
        let previousPoint = isActive(for: view) ? locationInWindow : nil
        dismiss()
        guard !text.isEmpty, let parent = view.window, parent.isVisible else { return }
        anchor = view
        let visibleBounds = view.bounds.intersection(view.visibleRect)
        let bounds = visibleBounds.isEmpty ? view.bounds : visibleBounds
        locationInWindow = point ?? previousPoint ?? view.convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        // Native labels, segmented controls and status items may handle the click themselves.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                                   .scrollWheel, .keyDown]) { [weak self] event in
            self?.dismiss()
            return event
        }
        let names = [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: parent, queue: .main) { [weak self, weak parent] _ in
                MainActor.assumeIsolated {
                    if name != NSWindow.didChangeOcclusionStateNotification || parent?.isVisible != true { self?.dismiss() }
                }
            }
        }
        attachment = view.observe(\.window) { [weak self, weak parent] view, _ in
            MainActor.assumeIsolated { if view.window !== parent { self?.dismiss() } }
        }
        let work = DispatchWorkItem { [weak self, weak view, weak parent] in
            guard let self, let view, self.anchor === view, let parent, view.window === parent,
                  !view.isHiddenOrHasHiddenAncestor, parent.isVisible, !parent.isMiniaturized else {
                self?.dismiss()
                return
            }
            self.show(text, scope: scope, on: view, in: parent)
        }
        pending = work
        if immediately { work.perform() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work) }
    }

    func move(for view: NSView, toWindowPoint point: NSPoint) {
        guard isActive(for: view), point != locationInWindow else { return }
        locationInWindow = point
        if let panel, let parent = view.window { position(panel, in: parent) }
    }

    private func screen(at point: NSPoint, in parent: NSWindow) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? parent.screen ?? NSScreen.main
    }

    private func position(_ panel: NSPanel, in parent: NSWindow) {
        let pointer = parent.convertPoint(toScreen: locationInWindow)
        guard let visible = screen(at: pointer, in: parent)?.visibleFrame else { return }
        let obstacle = (parent as? HoverHintObstacleProviding)?.hoverHintObstacle
        let reserved = obstacle?.isVisible == true ? obstacle?.frame.insetBy(dx: -4, dy: -4) : nil
        let size = panel.frame.size
        let x = min(max(pointer.x + 10, visible.minX), visible.maxX - size.width)
        let y = min(max(pointer.y - size.height / 2, visible.minY), visible.maxY - size.height)
        var origins = [
            NSPoint(x: x, y: min(pointer.y - 16, visible.maxY) - size.height),
            NSPoint(x: x, y: max(pointer.y + 12, visible.minY)),
            NSPoint(x: pointer.x + 12, y: y), NSPoint(x: pointer.x - 12 - size.width, y: y)
        ]
        if let reserved {
            origins += [NSPoint(x: x, y: reserved.minY - size.height), NSPoint(x: x, y: reserved.maxY),
                        NSPoint(x: reserved.maxX, y: y), NSPoint(x: reserved.minX - size.width, y: y)]
        }
        let frames = origins.map { NSRect(origin: $0, size: size) }
        guard let frame = frames.first(where: {
            visible.contains($0) && !$0.contains(pointer) && reserved?.intersects($0) != true
        }) else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        if panel.frame.origin != frame.origin { panel.setFrameOrigin(frame.origin) }
        if panel.parent !== parent { parent.addChildWindow(panel, ordered: .above) }
        else if !panel.isVisible { panel.orderFront(nil) }
    }

    private func show(_ text: String, scope: String, on view: NSView, in parent: NSWindow) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.identifier = .init("\(scope).action-hint-text")
        label.font = .systemFont(ofSize: 12)
        label.lineBreakStrategy = []
        guard let visible = screen(at: parent.convertPoint(toScreen: locationInWindow), in: parent)?.visibleFrame else { return }
        let width = max(1, min(280, visible.width - 16, ceil(label.fittingSize.width) + 4))
        let height = ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 18)
        let size = NSSize(width: width + 16, height: min(visible.height, height + 10))
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = parent.collectionBehavior
        panel.level = parent.level
        let appearance = view.effectiveAppearance
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let fill = dark ? NSColor(srgbRed: 0.33, green: 0.35, blue: 0.33, alpha: 1)
                        : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.95, alpha: 1)
        let ink = dark ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.93, alpha: 1)
                       : NSColor(srgbRed: 0.21, green: 0.27, blue: 0.24, alpha: 1)
        label.textColor = ink
        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true; background.layer?.cornerRadius = 5
        background.layer?.backgroundColor = fill.cgColor
        background.layer?.borderColor = ink.withAlphaComponent(dark ? 0.22 : 0.16).cgColor
        background.layer?.borderWidth = 1 / parent.backingScaleFactor
        background.layer?.masksToBounds = true
        background.identifier = .init("\(scope).action-hint")
        label.frame = background.bounds.insetBy(dx: 8, dy: 5)
        background.addSubview(label); panel.contentView = background
        panel.appearance = appearance
        self.panel = panel
        position(panel, in: parent)
    }

    func dismiss(for view: NSView) {
        if anchor === view { dismiss() }
    }

    func dismiss(in window: NSWindow) {
        if anchor?.window === window || panel?.parent === window { dismiss() }
    }

    private func dismiss() {
        pending?.cancel(); pending = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers.removeAll()
        attachment = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.close() }
        panel = nil; anchor = nil
    }
}

@MainActor
class ActionHintButton: NSButton {
    var hintScope: String { window is PinActionHintWindow ? "pin" : "patch" }
    private var hintText: String?
    private var tracking: NSTrackingArea?
    private(set) var isPointerInside = false
    override var toolTip: String? {
        get { hintText }
        set {
            guard hintText != newValue else { return }
            if accessibilityHelp() == nil || accessibilityHelp() == hintText { setAccessibilityHelp(newValue) }
            hintText = newValue
            if ActionHoverHint.shared.isActive(for: self) {
                if let newValue { ActionHoverHint.shared.schedule(for: self, text: newValue, scope: hintScope) }
                else { ActionHoverHint.shared.dismiss(for: self) }
            }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true; needsDisplay = true
        if let hintText, !hintText.isEmpty {
            ActionHoverHint.shared.schedule(for: self, text: hintText, scope: hintScope, atWindowPoint: event.locationInWindow)
        }
    }
    override func mouseMoved(with event: NSEvent) {
        ActionHoverHint.shared.move(for: self, toWindowPoint: event.locationInWindow)
        super.mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        resetPointerFeedback()
    }
    func resetPointerFeedback() {
        isPointerInside = false; needsDisplay = true
        ActionHoverHint.shared.dismiss(for: self)
    }
    override func mouseDown(with event: NSEvent) {
        ActionHoverHint.shared.dismiss(for: self)
        super.mouseDown(with: event)
    }
    override func performClick(_ sender: Any?) {
        ActionHoverHint.shared.dismiss(for: self)
        super.performClick(sender)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { resetPointerFeedback() }
    }
}

/// An independent tracking owner leaves the view's hit testing, dragging and keyboard handling intact.
@MainActor
private final class HoverHintTracking: NSObject {
    weak var view: NSView?
    var text: String?
    var textAtPoint: ((NSPoint) -> String?)?
    var tracking: NSTrackingArea?
    private var hoveredText: String?

    init(view: NSView) { self.view = view }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { update(with: event) }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) { update(with: event) }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        hoveredText = nil
        if let view { ActionHoverHint.shared.dismiss(for: view) }
    }

    private func update(with event: NSEvent) {
        update(atWindowPoint: event.locationInWindow)
    }

    func update(atWindowPoint point: NSPoint) {
        guard let view else { return }
        let message = textAtPoint?(view.convert(point, from: nil)) ?? text
        guard hoveredText != message else {
            ActionHoverHint.shared.move(for: view, toWindowPoint: point)
            return
        }
        // A covered pin's tracking event must not replace the visible pin's hint.
        if message != nil, let owner = view.window as? HoverHintObstacleProviding,
           !owner.allowsHoverHint(atWindowPoint: point) { return }
        hoveredText = message
        if let message {
            ActionHoverHint.shared.schedule(for: view, text: message, atWindowPoint: point)
        } else { ActionHoverHint.shared.dismiss(for: view) }
    }

    func install(on view: NSView, text: String?, textAtPoint: ((NSPoint) -> String?)?) {
        self.text = text; self.textAtPoint = textAtPoint
        hoveredText = nil
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        view.addTrackingArea(area); tracking = area
    }
}

@MainActor
extension NSView {
    private static var hoverHintKey: UInt8 = 0
    private var hintTracking: HoverHintTracking? {
        objc_getAssociatedObject(self, &NSView.hoverHintKey) as? HoverHintTracking
    }

    var patchHoverHint: String? {
        get { hintTracking?.text }
        set {
            let text = newValue.flatMap { $0.isEmpty ? nil : $0 }
            guard patchHoverHint != text else { return }
            setPatchHoverHint(text, textAtPoint: nil)
        }
    }

    func setPatchHoverHint(_ text: String?, textAtPoint: ((NSPoint) -> String?)?) {
        if accessibilityHelp() == nil || accessibilityHelp() == patchHoverHint { setAccessibilityHelp(text) }
        let wasActive = ActionHoverHint.shared.isActive(for: self)
        if text == nil && textAtPoint == nil {
            ActionHoverHint.shared.dismiss(for: self)
            if let area = hintTracking?.tracking { removeTrackingArea(area) }
            objc_setAssociatedObject(self, &NSView.hoverHintKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return
        }
        let binding = hintTracking ?? HoverHintTracking(view: self)
        objc_setAssociatedObject(self, &NSView.hoverHintKey, binding, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        binding.install(on: self, text: text, textAtPoint: textAtPoint)
        if wasActive, let window {
            binding.update(atWindowPoint: window.mouseLocationOutsideOfEventStream)
        }
    }
}

final class HoverHintLabel: NSTextField {
    override var toolTip: String? {
        get { patchHoverHint }
        set { patchHoverHint = newValue }
    }
}
