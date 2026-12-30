import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Clean outlined single-line text input with crisp 1.5pt border and focus ring (no drop shadows).
struct GlassTextField: View {
    var placeholder: String = ""
    @Binding var text: String
    var font: Font = .body
    var compact: Bool = false
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    private var cornerRadius: CGFloat { compact ? 6.5 : 7.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .focused($isFocused)
            .onSubmit {
                onSubmit?()
            }
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 6)
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        isFocused
                            ? Color.accentColor.opacity(0.90)
                            : (isHovered ? Color.primary.opacity(0.28) : Color.primary.opacity(0.16)),
                        lineWidth: isFocused ? 1.4 : 1.15
                    )
                    .allowsHitTesting(false)
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius + 1, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 2)
                        .padding(-1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

/// Clean outlined password input matching `GlassTextField`.
struct GlassSecureField: View {
    var placeholder: String = ""
    @Binding var text: String
    var font: Font = .body
    var compact: Bool = false

    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    private var cornerRadius: CGFloat { compact ? 6.5 : 7.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        SecureField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .focused($isFocused)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 6)
            .background(Color(nsColor: .textBackgroundColor), in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        isFocused
                            ? Color.accentColor.opacity(0.90)
                            : (isHovered ? Color.primary.opacity(0.28) : Color.primary.opacity(0.16)),
                        lineWidth: isFocused ? 1.4 : 1.15
                    )
                    .allowsHitTesting(false)
            }
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: cornerRadius + 1, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 2)
                        .padding(-1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

/// Clean outlined search input with leading magnifying glass and trailing clear button.
struct GlassSearchField: View {
    var placeholder: String
    @Binding var text: String
    var compact: Bool = true

    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    private var cornerRadius: CGFloat { compact ? 6.5 : 7.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isFocused ? Color.accentColor : Color.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(compact ? .caption : .callout)
                .focused($isFocused)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 4 : 5.5)
        .background(Color(nsColor: .textBackgroundColor), in: shape)
        .overlay {
            shape
                .strokeBorder(
                    isFocused
                        ? Color.accentColor.opacity(0.90)
                        : (isHovered ? Color.primary.opacity(0.28) : Color.primary.opacity(0.16)),
                    lineWidth: isFocused ? 1.4 : 1.15
                )
                .allowsHitTesting(false)
        }
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: cornerRadius + 1, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 2)
                    .padding(-1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .onHover { isHovered = $0 }
    }
}

/// Interactive pill/button outline with crisp 1.25pt border (no shadow, no hover flicker).
struct GlassPillModifier: ViewModifier {
    var isActive: Bool = false
    var isDisabled: Bool = false
    var cornerRadius: CGFloat = 7
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                isActive
                    ? Color.accentColor
                    : (isHovered && !isDisabled ? Color.primary.opacity(0.07) : Color(nsColor: .controlBackgroundColor)),
                in: shape
            )
            .overlay {
                shape
                    .strokeBorder(
                        isActive
                            ? Color.accentColor
                            : (isHovered && !isDisabled ? Color.primary.opacity(0.36) : Color.primary.opacity(0.22)),
                        lineWidth: 1.25
                    )
                    .allowsHitTesting(false)
            }
            .opacity(isDisabled ? 0.52 : 1.0)
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

extension View {
    func glassPill(isActive: Bool = false, isDisabled: Bool = false, cornerRadius: CGFloat = 7) -> some View {
        modifier(GlassPillModifier(isActive: isActive, isDisabled: isDisabled, cornerRadius: cornerRadius))
    }

    /// Persistent hover tooltip rendered in a non-activating borderless `NSPanel` so labels stay
    /// visible continuously while the pointer rests on an icon (even across SwiftUI updates or disabled states).
    func persistentTooltip(_ text: String) -> some View {
        overlay(
            TooltipAnchorRepresentable(text: text)
                .allowsHitTesting(false)
        )
    }

    /// Apple Finder-style path capsule with soft blue highlight ring when the pane is focused.
    func finderNavCapsule(isFocused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return self
            .background(
                isFocused
                    ? Color.accentColor.opacity(0.09)
                    : Color(nsColor: .controlBackgroundColor),
                in: shape
            )
            .overlay {
                shape
                    .strokeBorder(
                        isFocused ? Color.accentColor.opacity(0.58) : Color.primary.opacity(0.13),
                        lineWidth: isFocused ? 1.25 : 1.0
                    )
                    .allowsHitTesting(false)
            }
    }
}

/// Compact 22×22 macOS Finder-style icon button with subtle hover fill.
struct FinderNavIconButton: View {
    let systemImage: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    var compact: Bool = false
    var helpText: String = ""
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary.opacity(0.82))
                .frame(width: compact ? 19 : 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && !isDisabled ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.32 : 1.0)
        .onHover { isHovered = $0 }
        .persistentTooltip(helpText)
    }
}

/// Dedicated pill button separating Global Search clearly from the inline current-folder filter input.
struct FinderGlobalSearchButton: View {
    let title: String
    let compactTitle: String
    let tier: PaneWidthTier
    var isActive: Bool = false
    var helpText: String = ""
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let isIconOnly = (tier == .narrow)
        let displayLabel = (tier == .wide) ? title : compactTitle

        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: isActive ? "magnifyingglass.circle.fill" : "magnifyingglass.circle")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isActive ? Color.white : Color.accentColor)
                if !isIconOnly {
                    Text(displayLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.88))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, isIconOnly ? 0 : 6)
            .frame(width: isIconOnly ? 20 : nil, height: 20)
            .background(
                shape.fill(
                    isActive
                        ? Color.accentColor
                        : Color.accentColor.opacity(isHovered ? 0.16 : 0.08)
                )
            )
            .overlay(
                shape.strokeBorder(
                    isActive
                        ? Color.accentColor
                        : Color.accentColor.opacity(isHovered ? 0.45 : 0.24),
                    lineWidth: 0.85
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .persistentTooltip(helpText)
    }
}

// MARK: - Persistent Hover Tooltip Controller (Immune to NSToolTipManager Auto-Dismissal)

private final class TooltipBubbleNSView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
        refreshColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func setText(_ text: String) -> NSSize {
        label.stringValue = text
        layoutSubtreeIfNeeded()
        return fittingSize
    }
}

@MainActor
final class PersistentTooltipController {
    static let shared = PersistentTooltipController()

    private let panel: NSPanel
    private let bubbleView = TooltipBubbleNSView()
    private let anchors = NSHashTable<TooltipAnchorNSView>.weakObjects()
    private let windows = NSHashTable<NSWindow>.weakObjects()
    private var eventMonitor: Any?
    private var hoverDelayTask: Task<Void, Never>?
    private var keepAliveTimer: Timer?
    private var currentTargetKey: String?
    private var currentTargetText: String = ""
    private var currentRectProvider: (() -> NSRect?)?
    private var currentTextProvider: (() -> String)?
    private var suppressUntil: CFAbsoluteTime = 0
    private var lastEvaluatedMousePt: NSPoint = .zero

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 80, height: 24),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.contentView = bubbleView
        installEventMonitor()
    }

    func registerWindow(_ window: NSWindow) {
        windows.add(window)
    }

    func registerAnchor(_ anchor: TooltipAnchorNSView) {
        anchors.add(anchor)
    }

    func unregisterAnchor(_ anchor: TooltipAnchorNSView) {
        anchors.remove(anchor)
        if currentTargetKey == "view:\(ObjectIdentifier(anchor))" {
            hoverDelayTask?.cancel()
            hideTooltip()
        }
    }

    func dismissForInteraction() {
        suppressUntil = CFAbsoluteTimeGetCurrent() + 0.45
        hoverDelayTask?.cancel()
        hideTooltip()
    }

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDown, .leftMouseDragged, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown:
                self.dismissForInteraction()
            case .mouseMoved:
                self.evaluateHover(at: NSEvent.mouseLocation)
            default:
                break
            }
            return event
        }
    }

    private func clearNativeTooltips(in view: NSView) {
        if view.toolTip != nil {
            view.toolTip = nil
        }
        for sub in view.subviews {
            clearNativeTooltips(in: sub)
        }
    }

    private struct HoverMatch {
        let key: String
        let text: String
        let rect: NSRect
        let rectProvider: () -> NSRect?
        let textProvider: () -> String
    }

    private func matchToolbarItem(in items: [NSToolbarItem], activeWin: NSWindow, screenPt: NSPoint) -> HoverMatch? {
        for item in items {
            if let group = item as? NSToolbarItemGroup,
               let subMatch = matchToolbarItem(in: group.subitems, activeWin: activeWin, screenPt: screenPt) {
                return subMatch
            }
            guard let view = item.view, view.window === activeWin, !view.isHiddenOrHasHiddenAncestor else { continue }
            if item.toolTip != nil {
                item.toolTip = nil
            }
            if view.toolTip != nil {
                view.toolTip = nil
            }
            let rect = activeWin.convertToScreen(view.convert(view.bounds, to: nil))
            let trimmed = item.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if rect.contains(screenPt) && !trimmed.isEmpty {
                let key = "tb:\(ObjectIdentifier(activeWin)):\(item.itemIdentifier.rawValue)"
                return HoverMatch(
                    key: key,
                    text: trimmed,
                    rect: rect,
                    rectProvider: { [weak activeWin, weak view] in
                        guard let w = activeWin, let v = view, v.window === w, !v.isHiddenOrHasHiddenAncestor else { return nil }
                        return w.convertToScreen(v.convert(v.bounds, to: nil))
                    },
                    textProvider: { [weak item] in
                        item?.label.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    }
                )
            }
        }
        return nil
    }

    private func findHoverMatch(at screenPt: NSPoint) -> HoverMatch? {
        guard NSApp.isActive,
              NSEvent.pressedMouseButtons == 0,
              CFAbsoluteTimeGetCurrent() >= suppressUntil else { return nil }
        guard let rootWin = NSApp.keyWindow ?? NSApp.mainWindow, rootWin.isVisible else { return nil }
        let activeWin = rootWin.attachedSheet ?? rootWin

        if let toolbar = activeWin.toolbar,
           let tbMatch = matchToolbarItem(in: toolbar.items, activeWin: activeWin, screenPt: screenPt) {
            return tbMatch
        }

        var bestMatch: HoverMatch?
        var bestArea: CGFloat = .infinity
        for anchor in anchors.allObjects {
            guard anchor.window === activeWin,
                  !anchor.isHiddenOrHasHiddenAncestor,
                  !anchor.tooltipText.isEmpty,
                  anchor.bounds.width > 0,
                  anchor.bounds.height > 0 else { continue }
            if let sv = anchor.superview, sv.toolTip != nil {
                sv.toolTip = nil
            }
            let rect = activeWin.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            if rect.contains(screenPt) {
                let area = rect.width * rect.height
                if area < bestArea {
                    bestArea = area
                    let key = "view:\(ObjectIdentifier(anchor))"
                    let text = anchor.tooltipText
                    bestMatch = HoverMatch(
                        key: key,
                        text: text,
                        rect: rect,
                        rectProvider: { [weak activeWin, weak anchor] in
                            guard let w = activeWin, let a = anchor, a.window === w, !a.isHiddenOrHasHiddenAncestor else { return nil }
                            return w.convertToScreen(a.convert(a.bounds, to: nil))
                        },
                        textProvider: { [weak anchor] in
                            anchor?.tooltipText ?? ""
                        }
                    )
                }
            }
        }
        return bestMatch
    }

    private func evaluateHover(at screenPt: NSPoint) {
        if currentTargetKey != nil && hypot(screenPt.x - lastEvaluatedMousePt.x, screenPt.y - lastEvaluatedMousePt.y) < 1.5 {
            return
        }
        lastEvaluatedMousePt = screenPt
        guard let match = findHoverMatch(at: screenPt) else {
            hoverDelayTask?.cancel()
            hideTooltip()
            return
        }

        if match.key == currentTargetKey {
            currentRectProvider = match.rectProvider
            currentTextProvider = match.textProvider
            if panel.isVisible && match.text != currentTargetText {
                currentTargetText = match.text
                positionPanel(text: match.text, anchorRect: match.rect)
            }
            return
        }

        currentTargetKey = match.key
        currentTargetText = match.text
        currentRectProvider = match.rectProvider
        currentTextProvider = match.textProvider
        let delayMs = panel.isVisible ? 70 : 180
        hoverDelayTask?.cancel()
        hoverDelayTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            self?.presentCurrentIfStillHovered()
        }
    }

    private func presentCurrentIfStillHovered() {
        guard NSApp.isActive,
              CFAbsoluteTimeGetCurrent() >= suppressUntil,
              let rect = currentRectProvider?(),
              rect.contains(NSEvent.mouseLocation) else {
            hideTooltip()
            return
        }
        let liveText = currentTextProvider?() ?? currentTargetText
        guard !liveText.isEmpty else {
            hideTooltip()
            return
        }
        currentTargetText = liveText
        positionPanel(text: liveText, anchorRect: rect)
        panel.orderFront(nil)
        startKeepAliveTimerIfNeeded()
    }

    private func positionPanel(text: String, anchorRect: NSRect) {
        let size = bubbleView.setText(text)
        let centerX = anchorRect.midX
        var originX = round(centerX - size.width / 2)
        var originY = round(anchorRect.minY - size.height - 6)

        if let screen = NSScreen.screens.first(where: { $0.frame.contains(anchorRect.origin) || $0.frame.intersects(anchorRect) }) ?? NSScreen.main {
            let visible = screen.visibleFrame.insetBy(dx: 6, dy: 4)
            if originY < visible.minY {
                originY = round(anchorRect.maxY + 6)
            }
            originX = min(max(originX, visible.minX), max(visible.minX, visible.maxX - size.width))
            originY = min(max(originY, visible.minY), max(visible.minY, visible.maxY - size.height))
        }
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
    }

    private func startKeepAliveTimerIfNeeded() {
        guard keepAliveTimer == nil else { return }
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard NSApp.isActive,
                      CFAbsoluteTimeGetCurrent() >= self.suppressUntil,
                      let rect = self.currentRectProvider?(),
                      rect.contains(NSEvent.mouseLocation) else {
                    self.hideTooltip()
                    return
                }
                let liveText = self.currentTextProvider?() ?? self.currentTargetText
                if !liveText.isEmpty && liveText != self.currentTargetText {
                    self.currentTargetText = liveText
                    self.positionPanel(text: liveText, anchorRect: rect)
                }
            }
        }
    }

    private func hideTooltip() {
        currentTargetKey = nil
        currentTargetText = ""
        currentRectProvider = nil
        currentTextProvider = nil
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}

private struct TooltipAnchorRepresentable: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> TooltipAnchorNSView {
        let v = TooltipAnchorNSView()
        v.tooltipText = text
        return v
    }

    func updateNSView(_ nsView: TooltipAnchorNSView, context: Context) {
        nsView.tooltipText = text
    }
}

final class TooltipAnchorNSView: NSView {
    var tooltipText: String = ""

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            PersistentTooltipController.shared.registerAnchor(self)
        } else {
            PersistentTooltipController.shared.unregisterAnchor(self)
        }
    }
}

/// Crisp outlined segmented tab selector without drop shadows or redraw flicker.
struct GlassSegmentedControl: View {
    let items: [(tag: Int, title: String)]
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let isSelected = (selection == item.tag)
                Button {
                    selection = item.tag
                } label: {
                    Text(item.title)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.26), lineWidth: 1.25)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Color.primary.opacity(0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1.25)
                .allowsHitTesting(false)
        )
    }
}

/// Fast main-actor icon cache avoiding synchronous `NSWorkspace.icon(forFile:)` disk calls during resize animations.
@MainActor
enum LocalFileIconCache {
    private static let genericFolderIcon: NSImage = NSWorkspace.shared.icon(for: .folder)
    private static let genericFileIcon: NSImage = NSWorkspace.shared.icon(for: .data)
    private static var extensionIcons: [String: NSImage] = [:]
    private static var specialPathIcons: [String: NSImage] = [:]
    private static let maxSpecialPathEntries = 1024
    private static let homePath: String = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path

    static func icon(for url: URL, isDirectory: Bool) -> NSImage {
        let ext = url.pathExtension.lowercased()
        if isDirectory {
            if !ext.isEmpty || isSpecialFolder(url.standardizedFileURL.path) {
                return cachedSpecialPathIcon(for: url)
            }
            return genericFolderIcon
        }
        if ext.isEmpty {
            return genericFileIcon
        }
        if let cached = extensionIcons[ext] {
            return cached
        }
        let img: NSImage
        if let utType = UTType(filenameExtension: ext) {
            img = NSWorkspace.shared.icon(for: utType)
        } else {
            img = genericFileIcon
        }
        extensionIcons[ext] = img
        return img
    }

    private static func isSpecialFolder(_ path: String) -> Bool {
        if path == "/Applications" || path == homePath {
            return true
        }
        let ns = path as NSString
        let parent = ns.deletingLastPathComponent
        return parent == "/Users" || parent == homePath
    }

    private static func cachedSpecialPathIcon(for url: URL) -> NSImage {
        let key = url.standardizedFileURL.path
        if let cached = specialPathIcons[key] {
            return cached
        }
        if specialPathIcons.count >= maxSpecialPathEntries {
            specialPathIcons.removeAll(keepingCapacity: true)
        }
        let img = NSWorkspace.shared.icon(forFile: key)
        specialPathIcons[key] = img
        return img
    }
}

/// Discrete responsive width tier emitted with hysteresis so toolbars & tables
/// adapt smoothly without duplicating `ViewThatFits` subtrees or destroying `NSTextField` focus.
enum PaneWidthTier: Int, Equatable {
    case narrow = 0
    case medium = 1
    case wide = 2
}

struct PaneWidthTierReader: NSViewRepresentable {
    let narrowThreshold: CGFloat
    let wideThreshold: CGFloat
    @Binding var tier: PaneWidthTier

    init(
        narrowThreshold: CGFloat = 310,
        wideThreshold: CGFloat = 410,
        tier: Binding<PaneWidthTier>
    ) {
        self.narrowThreshold = narrowThreshold
        self.wideThreshold = wideThreshold
        self._tier = tier
    }

    func makeNSView(context: Context) -> WidthTierObserverNSView {
        let view = WidthTierObserverNSView()
        view.narrowThreshold = narrowThreshold
        view.wideThreshold = wideThreshold
        view.currentTier = tier
        view.onTierChange = { next in
            if tier != next {
                tier = next
            }
        }
        return view
    }

    func updateNSView(_ nsView: WidthTierObserverNSView, context: Context) {
        nsView.narrowThreshold = narrowThreshold
        nsView.wideThreshold = wideThreshold
        nsView.currentTier = tier
        nsView.onTierChange = { next in
            if tier != next {
                tier = next
            }
        }
        nsView.evaluateWidth(nsView.bounds.width)
    }
}

final class WidthTierObserverNSView: NSView {
    var narrowThreshold: CGFloat = 310
    var wideThreshold: CGFloat = 410
    var currentTier: PaneWidthTier = .wide
    var onTierChange: ((PaneWidthTier) -> Void)?
    private var lastDispatchedTier: PaneWidthTier?
    private weak var observedContainer: NSView?
    private var frameObserver: NSObjectProtocol?
    private let hysteresis: CGFloat = 6

    deinit {
        stopObserving()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopObserving()
            return
        }
        attachContainerObserver()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview != nil && window != nil {
            attachContainerObserver()
        }
    }

    private func stopObserving() {
        if let obs = frameObserver {
            NotificationCenter.default.removeObserver(obs)
            frameObserver = nil
        }
        observedContainer = nil
    }

    /// Walks up to the real AppKit clipping container (`PaneClipContainerView`) or fallback
    /// `NSSplitView` child / `NSHostingView` so intrinsic SwiftUI `HStack` width can NEVER mask the true pane width.
    private func findTrueContainerView() -> NSView? {
        var cursor: NSView? = self.superview
        var hostingFallback: NSView?
        while let v = cursor {
            if v is PaneClipContainerView {
                return v
            }
            if v is NSHostingView<AnyView> || String(describing: type(of: v)).contains("NSHostingView") {
                return v
            }
            if let sv = v.superview, sv is NSSplitView {
                return v
            }
            if hostingFallback == nil && String(describing: type(of: v)).contains("NSHostingView") {
                hostingFallback = v
            }
            cursor = v.superview
        }
        return hostingFallback ?? window?.contentView
    }

    private func attachContainerObserver() {
        guard let target = findTrueContainerView() else { return }
        if observedContainer !== target {
            stopObserving()
            observedContainer = target
            target.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: target,
                queue: .main
            ) { [weak self] _ in
                guard let self, let container = self.observedContainer else { return }
                self.evaluateWidth(container.bounds.width)
            }
        }
        evaluateWidth(target.bounds.width)
    }

    func evaluateWidth(_ fallbackWidth: CGFloat) {
        let measured = observedContainer?.bounds.width ?? findTrueContainerView()?.bounds.width ?? fallbackWidth
        guard measured > 1 else { return }
        let base = lastDispatchedTier ?? currentTier
        let next: PaneWidthTier
        switch base {
        case .narrow:
            if measured >= wideThreshold + hysteresis {
                next = .wide
            } else if measured >= narrowThreshold + hysteresis {
                next = .medium
            } else {
                next = .narrow
            }
        case .medium:
            if measured < narrowThreshold - hysteresis {
                next = .narrow
            } else if measured >= wideThreshold + hysteresis {
                next = .wide
            } else {
                next = .medium
            }
        case .wide:
            if measured < narrowThreshold - hysteresis {
                next = .narrow
            } else if measured < wideThreshold - hysteresis {
                next = .medium
            } else {
                next = .wide
            }
        }
        guard next != base else { return }
        lastDispatchedTier = next
        DispatchQueue.main.async { [weak self] in
            self?.onTierChange?(next)
        }
    }
}

/// Disables the flickering transient horizontal scroller on SwiftUI macOS `Table`'s backing `NSScrollView`.
/// Runs only on window attach (with one delayed retry) instead of inside `layout()` to avoid resize thrashing.
struct TableScrollerStabilizer: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollerStabilizerNSView {
        ScrollerStabilizerNSView()
    }

    func updateNSView(_ nsView: ScrollerStabilizerNSView, context: Context) {
        nsView.stabilizeIfNeeded()
    }
}

final class ScrollerStabilizerNSView: NSView {
    private weak var lastScrollView: NSScrollView?
    private var didScheduleRetry = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        didScheduleRetry = false
        stabilizeIfNeeded()
    }

    func stabilizeIfNeeded() {
        if let sv = lastScrollView, sv.window != nil {
            apply(to: sv)
            return
        }
        var current: NSView? = self.superview
        var depth = 0
        while let container = current, depth < 6 {
            if let found = findTableScrollView(in: container) {
                lastScrollView = found
                apply(to: found)
                return
            }
            if container is PaneClipContainerView || container is NSSplitView { break }
            current = container.superview
            depth += 1
        }
        if !didScheduleRetry {
            didScheduleRetry = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.stabilizeIfNeeded()
            }
        }
    }

    private func findTableScrollView(in root: NSView) -> NSScrollView? {
        for sub in root.subviews {
            if let sv = sub as? NSScrollView, sv.documentView is NSTableView {
                return sv
            }
            if let nested = findTableScrollView(in: sub) {
                return nested
            }
        }
        return nil
    }

    private func apply(to scrollView: NSScrollView) {
        if scrollView.hasHorizontalScroller {
            scrollView.hasHorizontalScroller = false
        }
        if scrollView.horizontalScrollElasticity != .none {
            scrollView.horizontalScrollElasticity = .none
        }
    }
}
