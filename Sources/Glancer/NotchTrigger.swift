import AppKit

/// Invisible buttons behind the camera notch. Clicking the notch opens the mirror.
@MainActor
final class NotchTrigger {
    var onClick: (NSView) -> Void = { _ in }
    var onRightClick: (NSView) -> Void = { _ in }
    private var panels: [NSPanel] = []
    /// What the panels were made for. Their own frames can't be compared, because macOS rounds them.
    private var notches: [NSRect] = []

    static func notch(of screen: NSScreen) -> NSRect? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else { return nil }
        return NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                      width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }

    static var isAvailable: Bool { NSScreen.screens.contains { notch(of: $0) != nil } }

    /// The trigger on the built-in display, for anchoring the popover.
    var anchor: NSView? { panels.first?.contentView }

    func contains(_ point: NSPoint) -> Bool { panels.contains { NSMouseInRect(point, $0.frame, false) } }

    func update(enabled: Bool) {
        let wanted = enabled ? NSScreen.screens.compactMap(Self.notch) : []
        guard wanted != notches else { return }
        notches = wanted
        panels.forEach { $0.orderOut(nil) }
        panels = wanted.map(makePanel)
    }

    private func makePanel(_ frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canHide = false // or ⌘H would switch the notch off
        panel.ignoresMouseEvents = false // set explicitly, so clear pixels still receive clicks
        let view = NotchView(frame: NSRect(origin: .zero, size: frame.size))
        view.onClick = { [weak self] in self?.onClick($0) }
        view.onRightClick = { [weak self] in self?.onRightClick($0) }
        panel.contentView = view
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return panel
    }
}

private final class NotchView: NSView {
    var onClick: (NSView) -> Void = { _ in }
    var onRightClick: (NSView) -> Void = { _ in }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) {
        event.modifierFlags.contains(.control) ? onRightClick(self) : onClick(self)
    }
    override func rightMouseDown(with _: NSEvent) { onRightClick(self) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Open Glancer" }
    override func accessibilityPerformPress() -> Bool { onClick(self); return true }
}
