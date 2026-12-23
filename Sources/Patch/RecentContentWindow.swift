// SPDX-FileCopyrightText: 2026 caijyii
// SPDX-License-Identifier: MIT

import AppKit

/// Formatting is shared by cards and accessibility labels and uses local calendar days.
enum RecentContentPresentation {
    static var historyExplanation: String {
        L("最多保留 30 条文字、20 张图片和 5 个视频。内容较大时，保留数量可能减少。\n\n最多置顶 4 条，计入各类上限。清空和自动清理都会保留置顶记录。\n\n退出 Patch 会清空所有记录，保留原视频。")
    }
    static func timeLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 60 { return L("刚刚") }
        if elapsed < 3600 {
            let count = Int(elapsed / 60)
            return AppLocalization.isEnglish && count == 1 ? L("1 分钟前") : LF("%d 分钟前", count)
        }
        if elapsed < 86400 {
            let count = Int(elapsed / 3600)
            return AppLocalization.isEnglish && count == 1 ? L("1 小时前") : LF("%d 小时前", count)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLocalization.isEnglish ? "en_US" : "zh_CN")
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = AppLocalization.isEnglish ? (sameYear ? "MMM d, HH:mm" : "yyyy-MM-dd HH:mm")
            : (sameYear ? "M月d日 HH:mm" : "yyyy/M/d HH:mm")
        return formatter.string(from: date)
    }
    static func groupTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return L("今天") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return L("昨天") }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLocalization.isEnglish ? "en_US" : "zh_CN")
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = AppLocalization.isEnglish ? (sameYear ? "MMM d" : "MMM d, yyyy")
            : (sameYear ? "M月d日" : "yyyy年M月d日")
        return formatter.string(from: date)
    }
}

private final class RecentPanelView: NSView {
    var onLayout: (() -> Void)?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) { WindowAmbientBackground.draw(in: self) }
    override func layout() { super.layout(); onLayout?() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
private final class RecentGridView: NSView { override var isFlipped: Bool { true } }

/// Keep AppKit's single selection, keyboard navigation and accessibility for the four filters.
private final class RecentTypeFilter: NSSegmentedControl {
    private var segmentFrames: [CGRect] {
        let rtl = userInterfaceLayoutDirection == .rightToLeft
        var offset: CGFloat = 0
        return (0..<segmentCount).map { index in
            let width = width(forSegment: index)
            let x = rtl ? bounds.maxX - offset - width : bounds.minX + offset
            offset += width
            return CGRect(x: x, y: bounds.minY, width: width, height: bounds.height)
        }
    }

    func hint(at point: CGPoint) -> String? {
        guard let index = segmentFrames.firstIndex(where: { $0.contains(point) }),
              let title = label(forSegment: index) else { return nil }
        return LF("筛选%@记录", title)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = SettingsControlSurface.cornerRadius
        // AppKit highlights the entire control while tracking a single segment.
        SettingsControlSurface.fill(in: effectiveAppearance, pressed: false).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        for (index, frame) in segmentFrames.enumerated() {
            let selected = isSelected(forSegment: index)
            if selected {
                // Give small white labels more contrast than the switch's checkmark needs.
                let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let accent = SettingsControlSurface.accent
                (accent.blended(withFraction: dark ? 0.22 : 0.08, of: .black) ?? accent).setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 2, dy: 2), xRadius: radius - 2, yRadius: radius - 2).fill()
            }
            let title = (label(forSegment: index) ?? "") as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .regular),
                .foregroundColor: selected ? NSColor.white : NSColor.labelColor
            ]
            let size = title.size(withAttributes: attributes)
            title.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2),
                       withAttributes: attributes)
        }
    }
}

@MainActor
private class RecentActionButton: ActionHintButton {
    override var hintScope: String { "history" }
}

private class RecentIconButton: RecentActionButton {
    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        if isEnabled && (selected || isPointerInside || isHighlighted) {
            let tint = selected ? SettingsControlSurface.accent : NSColor.labelColor
            let feedback: CGFloat = isHighlighted ? 0.18 : (isPointerInside ? 0.09 : 0)
            tint.withAlphaComponent((selected ? 0.14 : 0) + feedback).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
}

@MainActor
final class RecentContentWindowController: NSWindowController, NSWindowDelegate {
    private let store: RecentContentStore
    private let onEditImage: (RecentContentStore.Item) -> Void
    private let onPin: (RecentContentStore.Item) -> Void
    private let now: () -> Date
    private let pasteboard: NSPasteboard
    private let onCopy: () -> Void
    private let openVideo: (URL) -> Bool
    private let content = RecentPanelView()
    private let grid = RecentGridView()
    private let scroll = NSScrollView()
    private let status = NSTextField(labelWithString: "")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let clear = RecentActionButton(title: L("清空"), target: nil, action: nil)
    private let typeFilter = RecentTypeFilter(frame: .zero)
    private let info = RecentActionButton(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)!, target: nil, action: nil)
    private var groups: [(label: NSTextField, cards: [RecentCardView])] = []
    private var empty: NSTextField?
    private var refreshTimer: Timer?
    private var arranging = false
    private var displayedDay: Date?

    init(store: RecentContentStore, now: @escaping () -> Date = Date.init,
         pasteboard: NSPasteboard = .general, onCopy: @escaping () -> Void = {},
         openVideo: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
         onEditImage: @escaping (RecentContentStore.Item) -> Void = { _ in },
         onPin: @escaping (RecentContentStore.Item) -> Void) {
        self.store = store; self.now = now; self.pasteboard = pasteboard; self.onPin = onPin
        self.onEditImage = onEditImage
        self.onCopy = onCopy; self.openVideo = openVideo
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 560),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        PatchWindowTitle.apply(to: window, title: L("Patch · 剪贴记录")); window.minSize = CGSize(width: 460, height: 340)
        let initialFrame = window.frame
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.setFrame(initialFrame, display: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = WindowAmbientBackground.color
        window.contentView = content
        super.init(window: window)
        window.delegate = self
        clear.target = self; clear.action = #selector(clearCurrentFilter); clear.bezelStyle = .rounded
        clear.identifier = NSUserInterfaceItemIdentifier("history.clear")
        typeFilter.segmentCount = 4; typeFilter.selectedSegment = 0
        typeFilter.trackingMode = .selectOne
        typeFilter.segmentStyle = .rounded
        typeFilter.identifier = NSUserInterfaceItemIdentifier("history.filter")
        typeFilter.target = self; typeFilter.action = #selector(filterChanged)
        info.identifier = NSUserInterfaceItemIdentifier("history.info")
        info.isBordered = false; info.contentTintColor = .secondaryLabelColor
        info.image = info.image?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        info.target = self; info.action = #selector(showInfo)
        status.textColor = .secondaryLabelColor; status.font = .systemFont(ofSize: 12)
        status.identifier = NSUserInterfaceItemIdentifier("history.count")
        notice.textColor = .secondaryLabelColor; notice.font = .systemFont(ofSize: 11)
        notice.isHidden = true
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        scroll.documentView = grid
        for view in [status, info, clear, typeFilter, notice, scroll] { content.addSubview(view) }
        content.onLayout = { [weak self] in self?.layoutContent() }
        NotificationCenter.default.addObserver(self, selector: #selector(calendarContextChanged), name: .NSCalendarDayChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(calendarContextChanged), name: .NSSystemClockDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(calendarContextChanged), name: .NSSystemTimeZoneDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrollerStyleChanged), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        window.center(); reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit {
        refreshTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }
    private var selectedFilter: RecentContentStore.Filter {
        RecentContentStore.Filter(rawValue: typeFilter.selectedSegment) ?? .all
    }
    func reload() {
        let position = scroll.contentView.bounds.origin
        grid.subviews.forEach { $0.removeFromSuperview() }; groups.removeAll(); empty = nil
        let filtered = store.items.filter(selectedFilter.includes)
        let pinned = store.pinnedIDs.compactMap { id in filtered.first { $0.id == id } }
        let regular = filtered.filter { !store.isPinned($0.id) }
        clear.isEnabled = !regular.isEmpty
        clear.title = L("清空")
        let clearDescription: String
        switch selectedFilter {
        case .all: clearDescription = L("清空所有分类的记录，保留置顶记录")
        case .images: clearDescription = L("清空图片记录，保留置顶记录")
        case .text: clearDescription = L("清空文本记录，保留置顶记录")
        case .videos: clearDescription = L("清空视频记录，保留置顶记录")
        }
        clear.toolTip = clearDescription; clear.setAccessibilityLabel(clearDescription)
        if let window { PatchWindowTitle.apply(to: window, title: L("Patch · 剪贴记录")) }
        status.stringValue = AppLocalization.isEnglish && filtered.count == 1
            ? L("共 1 条") : LF("共 %d 条", filtered.count)
        let titles = [L("全部"), L("图片"), L("文本"), L("视频")]
        if titles.indices.contains(where: { typeFilter.label(forSegment: $0) != titles[$0] }) {
            for (index, title) in titles.enumerated() {
                typeFilter.setLabel(title, forSegment: index)
                typeFilter.setWidth(max(52, ceil((title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width) + 28), forSegment: index)
            }
            typeFilter.setAccessibilityLabel(L("内容类型"))
            typeFilter.setPatchHoverHint(L("筛选剪贴记录")) { [weak typeFilter] point in
                typeFilter?.hint(at: point)
            }
        }
        let explanation = RecentContentPresentation.historyExplanation
        info.toolTip = explanation
        info.setAccessibilityLabel(explanation); info.setAccessibilityHelp(explanation)
        notice.stringValue = store.notice.map { L($0) } ?? ""; notice.isHidden = store.notice == nil
        let current = now()
        let calendar = Calendar.current
        displayedDay = calendar.startOfDay(for: current)
        func addGroup(_ items: [RecentContentStore.Item], title: String, key: String, isPinned: Bool) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .medium); label.textColor = .secondaryLabelColor
            label.identifier = NSUserInterfaceItemIdentifier("history.group.\(key)")
            grid.addSubview(label)
            let cards = items.map { item in
                let card = RecentCardView(item: item, now: current, isPinned: isPinned)
                card.pin.target = self; card.pin.action = #selector(pinItem(_:))
                card.historyPin.target = self; card.historyPin.action = #selector(toggleHistoryPin(_:))
                card.remove.target = self; card.remove.action = #selector(removeItem(_:))
                card.edit?.target = self; card.edit?.action = #selector(editImage(_:))
                card.copy.target = self; card.copy.action = #selector(copyItem(_:))
                grid.addSubview(card)
                return card
            }
            groups.append((label, cards))
        }
        if !pinned.isEmpty { addGroup(pinned, title: L("已置顶"), key: "pinned", isPinned: true) }
        let days = Dictionary(grouping: regular) { calendar.startOfDay(for: $0.date) }
        for day in days.keys.sorted(by: >) {
            addGroup(days[day]!, title: RecentContentPresentation.groupTitle(day, now: current, calendar: calendar),
                     key: String(Int(day.timeIntervalSince1970)), isPinned: false)
        }
        if filtered.isEmpty {
            let label = NSTextField(wrappingLabelWithString: store.items.isEmpty
                ? L("还没有剪贴记录\n截图或复制内容后，会显示在这里。") : L("没有这类剪贴记录"))
            label.identifier = NSUserInterfaceItemIdentifier("history.empty")
            label.alignment = .center; label.textColor = .secondaryLabelColor; label.font = .systemFont(ofSize: 13)
            grid.addSubview(label); empty = label
        }
        layoutContent()
        let maximum = max(0, grid.bounds.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: min(position.y, maximum)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    private func layoutContent() {
        guard !arranging else { return }
        arranging = true; defer { arranging = false }
        let layoutBounds = window.map { content.convert($0.contentLayoutRect, from: nil) } ?? content.bounds
        let width = layoutBounds.width
        let topInset = layoutBounds.minY
        clear.frame = CGRect(x: width - 90, y: topInset + 13, width: 74, height: 30)
        info.frame = CGRect(x: clear.frame.minX - 32, y: topInset + 16, width: 24, height: 24)
        let filterWidth = typeFilter.fittingSize.width
        typeFilter.frame = CGRect(x: 18, y: topInset + 14, width: filterWidth, height: 28)
        let countWidth = ceil(max(status.intrinsicContentSize.width, status.fittingSize.width))
        status.frame = CGRect(x: info.frame.minX - countWidth - 10, y: topInset + 20, width: countWidth, height: 18)
        let compactHeader = typeFilter.frame.maxX + 10 > status.frame.minX
        if compactHeader {
            status.frame.origin = CGPoint(x: 18, y: topInset + 49)
            info.frame.origin = CGPoint(x: status.frame.maxX + 10, y: topInset + 46)
        }
        let headerHeight: CGFloat = compactHeader ? 84 : 56
        let rowTop = topInset + headerHeight
        let noticeWidth = max(80, width - 36)
        let noticeHeight = notice.isHidden ? 0 : max(28, ceil(notice.attributedStringValue.boundingRect(
            with: CGSize(width: noticeWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 12)
        notice.frame = CGRect(x: 18, y: rowTop, width: noticeWidth, height: noticeHeight)
        let top = rowTop + noticeHeight
        scroll.frame = CGRect(x: 0, y: top, width: width, height: max(80, layoutBounds.maxY - top - 16))
        scroll.tile()
        let gridWidth = scroll.contentView.bounds.width
        // Put the scroller inside the outer margin instead of adding its width
        // only on the right. Both styles leave equal space around the cards.
        let track = NSScroller.scrollerWidth(for: .regular, scrollerStyle: scroll.scrollerStyle)
        let sideInset = max(24, track + 6)
        let usableWidth = max(1, width - sideInset * 2)
        let gap: CGFloat = 12
        // Keep the complete type/time caption beside the card actions; narrow windows
        // use fewer columns instead of truncating the timestamp.
        let minimumCardWidth = max(238, groups.flatMap(\.cards).map {
            ceil($0.metadata.intrinsicContentSize.width) + ($0.edit == nil ? 120 : 152)
        }.max() ?? 0)
        let columns = max(1, min(3, Int((usableWidth + gap) / (minimumCardWidth + gap))))
        let cardWidth = floor((usableWidth - CGFloat(columns - 1) * gap) / CGFloat(columns))
        let cardsWidth = CGFloat(columns) * cardWidth + CGFloat(columns - 1) * gap
        let cardsX = (width - cardsWidth) / 2
        let cardHeight: CGFloat = 206
        var y: CGFloat = 0
        for group in groups {
            group.label.frame = CGRect(x: cardsX + 2, y: y + 2, width: cardsWidth - 4, height: 18)
            y += 30
            for (index, card) in group.cards.enumerated() {
                card.frame = CGRect(x: cardsX + CGFloat(index % columns) * (cardWidth + gap),
                                    y: y + CGFloat(index / columns) * (cardHeight + gap), width: cardWidth, height: cardHeight)
                card.needsLayout = true
                card.layoutSubtreeIfNeeded()
            }
            y += CGFloat((group.cards.count + columns - 1) / columns) * (cardHeight + gap) + 12
        }
        grid.frame = CGRect(x: 0, y: 0, width: gridWidth, height: max(scroll.contentView.bounds.height, y))
        empty?.frame = CGRect(x: cardsX + 20, y: 68, width: cardsWidth - 40, height: 60)
    }
    @objc private func filterChanged() {
        scroll.contentView.scroll(to: .zero)
        reload()
    }
    @objc private func scrollerStyleChanged() { content.needsLayout = true }
    @objc private func calendarContextChanged() { if window?.isVisible == true { reload() } }
    @objc private func clearCurrentFilter() {
        guard clear.isEnabled else { return }
        store.clear(selectedFilter)
    }
    @objc private func toggleHistoryPin(_ sender: NSButton) {
        guard let value = sender.identifier?.rawValue, let id = UUID(uuidString: value) else { return }
        store.toggleHistoryPin(id)
        if store.isPinned(id) {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    @objc private func showInfo() {
        let click = NSApp.currentEvent.flatMap { event -> NSPoint? in
            guard event.window === info.window, [.leftMouseDown, .leftMouseUp].contains(event.type),
                  info.bounds.contains(info.convert(event.locationInWindow, from: nil)) else { return nil }
            return event.locationInWindow
        }
        ActionHoverHint.shared.schedule(for: info, text: RecentContentPresentation.historyExplanation,
                                        scope: info.hintScope, atWindowPoint: click, immediately: true)
    }
    @objc private func removeItem(_ sender: NSButton) {
        if let value = sender.identifier?.rawValue, let id = UUID(uuidString: value) { store.remove(id) }
    }
    private func copyText(_ item: RecentContentStore.Item) throws {
        guard case .text(let text) = item.content else { return }
        let value = NSPasteboardItem()
        guard value.setString(text, forType: .string) else { throw PatchError(message: L("复制失败 · 可重试")) }
        if let rich = item.richText {
            guard value.setData(try ImageToolsUI.portableTextRTF(rich), forType: .rtf) else {
                throw PatchError(message: L("复制失败 · 可重试"))
            }
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([value]) else { throw PatchError(message: L("复制失败 · 可重试")) }
    }
    @objc private func editImage(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue,
              let item = store.items.first(where: { $0.id.uuidString == id }), case .image = item.content else { return }
        onEditImage(item)
    }
    @objc private func pinItem(_ sender: NSButton) {
        guard let value = sender.identifier?.rawValue,
              let item = store.items.first(where: { $0.id.uuidString == value }) else { return }
        if case .video(let video) = item.content {
            guard video.isAvailable else { showUnavailableVideo(); return }
            if !openVideo(video.url) {
                notice.stringValue = L("无法打开视频，请检查默认播放器或在 Finder 中打开。")
                notice.isHidden = false; layoutContent()
            }
            return
        }
        onPin(item)
    }
    private func showUnavailableVideo() {
        notice.stringValue = L("原视频已移动、删除或无法访问，请重新复制该文件。")
        notice.isHidden = false; layoutContent()
    }
    @objc private func copyItem(_ sender: RecentCopyButton) {
        guard let value = sender.identifier?.rawValue,
              let item = store.items.first(where: { $0.id.uuidString == value }) else { return }
        do {
            switch item.content {
            case .image(let data, _, let scale):
                guard let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    sender.showResult(success: false); return
                }
                try ImageToolsUI.copyPNG(image, pixelScale: scale, to: pasteboard)
            case .text:
                try copyText(item)
            case .video(let video):
                guard video.isAvailable else { showUnavailableVideo(); sender.showResult(success: false); return }
                pasteboard.clearContents()
                guard pasteboard.writeObjects([video.url as NSURL]) else { sender.showResult(success: false); return }
            }
            onCopy(); sender.showResult(success: true)
        } catch { sender.showResult(success: false) }
    }
    @objc private func timeContextChanged() {
        guard window?.isVisible == true else { return }
        let current = now()
        if displayedDay != Calendar.current.startOfDay(for: current) { reload() }
        else {
            groups.flatMap(\.cards).forEach { $0.refreshTime(current) }
            content.needsLayout = true
        }
    }
    override func showWindow(_ sender: Any?) {
        if let window { WindowActivationCoordinator.shared.register(window) }
        reload(); super.showWindow(sender); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if refreshTimer == nil {
            let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.timeContextChanged() }
            }
            timer.tolerance = 2; RunLoop.main.add(timer, forMode: .common); refreshTimer = timer
        }
    }
    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate(); refreshTimer = nil; ActionHoverHint.shared.dismiss(for: info)
        // Closed cards must release their copies of records evicted by the store.
        grid.subviews.forEach { $0.removeFromSuperview() }; groups.removeAll(); empty = nil
    }

}

private final class RecentMetadataLabel: NSTextField {
    // The label is part of the card's pin/open target, not a separate control.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class RecentCardView: NSView {
    let pin: RecentItemButton
    let historyPin: RecentIconButton
    private(set) var edit: RecentActionButton?
    let remove: NSButton
    let copy: RecentCopyButton
    let metadata: RecentMetadataLabel
    override var isFlipped: Bool { true }
    init(item: RecentContentStore.Item, now: Date, isPinned: Bool) {
        pin = RecentItemButton(item: item, now: now)
        historyPin = RecentIconButton(image: NSImage(systemSymbolName: "arrow.up.to.line", accessibilityDescription: nil)!,
                                      target: nil, action: nil)
        metadata = RecentMetadataLabel(labelWithString: pin.caption)
        copy = RecentCopyButton(item: item)
        remove = RecentIconButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: L("删除这条记录"))!, target: nil, action: nil)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("history.card.\(item.id.uuidString)")
        pin.identifier = NSUserInterfaceItemIdentifier(item.id.uuidString)
        historyPin.identifier = pin.identifier
        historyPin.isBordered = false
        historyPin.state = isPinned ? .on : .off
        historyPin.contentTintColor = isPinned ? SettingsControlSurface.accent : .secondaryLabelColor
        historyPin.toolTip = isPinned ? L("取消置顶") : L("置顶")
        historyPin.setAccessibilityLabel(isPinned ? LF("取消置顶%@：%@", item.kindTitle, item.title)
                                                   : LF("置顶%@：%@", item.kindTitle, item.title))
        remove.identifier = pin.identifier
        copy.identifier = pin.identifier
        metadata.identifier = NSUserInterfaceItemIdentifier("history.metadata.\(item.id.uuidString)")
        metadata.font = .systemFont(ofSize: 11); metadata.textColor = .secondaryLabelColor
        metadata.lineBreakMode = .byClipping; metadata.usesSingleLineMode = true
        metadata.setAccessibilityElement(false)
        remove.isBordered = false; remove.contentTintColor = .secondaryLabelColor
        remove.toolTip = L("删除这条记录"); remove.setAccessibilityLabel(LF("删除%@：%@", item.kindTitle, item.title))
        addSubview(pin); addSubview(metadata); addSubview(historyPin); addSubview(copy); addSubview(remove)
        if case .image = item.content {
            let button = RecentIconButton(image: NSImage(systemSymbolName: SelectionButton.annotationSymbol, accessibilityDescription: L("标注"))!,
                                          target: nil, action: nil)
            button.identifier = pin.identifier
            button.isBordered = false; button.contentTintColor = .secondaryLabelColor
            button.toolTip = L("标注")
            button.setAccessibilityLabel(LF("标注图片：%@", item.title))
            edit = button
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layout() {
        super.layout(); pin.frame = bounds
        remove.frame = CGRect(x: bounds.width - 36, y: bounds.height - 36, width: 28, height: 28)
        copy.frame = remove.frame.offsetBy(dx: -32, dy: 0)
        edit?.frame = copy.frame.offsetBy(dx: -32, dy: 0)
        historyPin.frame = (edit?.frame ?? copy.frame).offsetBy(dx: -32, dy: 0)
        metadata.frame = CGRect(x: 12, y: copy.frame.midY - 9, width: max(0, historyPin.frame.minX - 20), height: 18)
    }
    func refreshTime(_ now: Date) {
        pin.refreshTime(now)
        metadata.stringValue = pin.caption
    }
}

private final class RecentCopyButton: RecentIconButton {
    private var reset: DispatchWorkItem?
    init(item: RecentContentStore.Item) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        imagePosition = .imageOnly; isBordered = false; contentTintColor = .secondaryLabelColor
        toolTip = L("复制这条记录")
        setAccessibilityLabel(LF("复制%@：%@", item.kindTitle, item.title))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { reset?.cancel() }
    func showResult(success: Bool) {
        reset?.cancel()
        let message = L(success ? "已复制" : "复制失败 · 可重试")
        image = NSImage(systemSymbolName: success ? "checkmark" : "exclamationmark.circle", accessibilityDescription: nil)
        toolTip = message; setAccessibilityValue(message)
        NSAccessibility.post(element: self, notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        let work = DispatchWorkItem { [weak self] in
            self?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            self?.toolTip = L("复制这条记录"); self?.setAccessibilityValue(nil)
        }
        reset = work; DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
}

private final class RecentItemButtonCell: NSButtonCell {
    override func hitTest(for event: NSEvent, in cellFrame: NSRect, of controlView: NSView) -> NSCell.HitResult {
        // The button draws the entire card, including the space around a fitted thumbnail.
        let point = controlView.convert(event.locationInWindow, from: nil)
        guard controlView.isMousePoint(point, in: cellFrame) else { return [] }
        return isEnabled ? [.contentArea, .trackableArea] : [.contentArea]
    }
}

private final class RecentItemButton: RecentActionButton {
    private let item: RecentContentStore.Item
    private var time: String
    var caption: String { "\(item.kindTitle) · \(time)" }
    override var isFlipped: Bool { true }
    init(item: RecentContentStore.Item, now: Date) {
        self.item = item; time = RecentContentPresentation.timeLabel(item.date, now: now)
        super.init(frame: .zero)
        cell = RecentItemButtonCell()
        title = item.title; isBordered = false; setButtonType(.momentaryPushIn)
        refreshAccessibility()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    func refreshTime(_ now: Date) {
        time = RecentContentPresentation.timeLabel(item.date, now: now)
        refreshAccessibility()
        needsDisplay = true
    }
    private func refreshAccessibility() {
        setAccessibilityLabel(LF(item.isPinnable ? "贴出%@，%@：%@" : "打开%@，%@：%@", item.kindTitle, time, item.title))
        toolTip = L(item.isPinnable ? "贴出这条记录" : "打开视频")
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 10, yRadius: 10).fill() }
    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.setFill(); shape.fill()
        if isPointerInside || isHighlighted {
            let accent = SettingsControlSurface.accent
            accent.withAlphaComponent(isHighlighted ? 0.12 : 0.055).setFill(); shape.fill()
            accent.withAlphaComponent(isHighlighted ? 1 : 0.84).setStroke()
        } else {
            NSColor.separatorColor.withAlphaComponent(0.18).setStroke()
        }
        shape.lineWidth = 1; shape.stroke()
        let preview = CGRect(x: 12, y: 12, width: bounds.width - 24,
                             height: bounds.height - (item.isPinnable ? 56 : 76))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: preview, xRadius: 5, yRadius: 5).addClip()
        if let thumbnail = item.thumbnail {
            for row in 0...Int(preview.height / 10) { for column in 0...Int(preview.width / 10) {
                NSColor(calibratedWhite: (row + column).isMultiple(of: 2) ? 0.82 : 0.94, alpha: 1).setFill()
                CGRect(x: preview.minX + CGFloat(column * 10), y: preview.minY + CGFloat(row * 10), width: 10, height: 10).fill()
            } }
            let factor = min(preview.width / thumbnail.size.width, preview.height / thumbnail.size.height)
            let size = CGSize(width: thumbnail.size.width * factor, height: thumbnail.size.height * factor)
            NSGraphicsContext.current?.imageInterpolation = .high
            thumbnail.draw(in: CGRect(x: preview.midX - size.width / 2, y: preview.midY - size.height / 2, width: size.width, height: size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else if case .video = item.content {
            NSImage(systemSymbolName: "video", accessibilityDescription: nil)?.draw(in:
                CGRect(x: preview.midX - 22, y: preview.midY - 18, width: 44, height: 36))
        } else if case .text(let text) = item.content {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping; paragraph.lineSpacing = 4
            let prefix = String(text.prefix(2000))
            let styled = item.richText.map { NSMutableAttributedString(attributedString:
                $0.attributedSubstring(from: NSRange(location: 0, length: (prefix as NSString).length))) }
                ?? NSMutableAttributedString(string: prefix, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor])
            styled.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: styled.length))
            styled.draw(with: preview.insetBy(dx: 6, dy: 5), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        NSGraphicsContext.restoreGraphicsState()
        if case .video = item.content {
            let badge = CGRect(x: preview.midX - 16, y: preview.midY - 16, width: 32, height: 32)
            NSColor.black.withAlphaComponent(0.55).setFill(); NSBezierPath(ovalIn: badge).fill()
            NSColor.white.setFill()
            let play = NSBezierPath(); play.move(to: CGPoint(x: badge.minX + 13, y: badge.minY + 9))
            play.line(to: CGPoint(x: badge.minX + 23, y: badge.midY)); play.line(to: CGPoint(x: badge.minX + 13, y: badge.maxY - 9))
            play.close(); play.fill()
        }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        if case .video = item.content {
            (item.title as NSString).draw(in: CGRect(x: 14, y: bounds.height - 54, width: bounds.width - 28, height: 18),
                withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph])
        }
    }
}
