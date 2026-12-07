import SwiftUI
import AppKit

/// Natychmiastowa podpowiedź pojawiająca się od razu po najechaniu kursorem (bez opóźnienia systemowego `.help`),
/// wyświetlana w niezależnym oknie pomocniczym, dzięki czemu nie jest przycinana przez pasek narzędzi.
@MainActor
final class InstantTooltipController {
    static let shared = InstantTooltipController()

    private var panel: NSPanel?
    private var label: NSTextField?
    private weak var currentAnchor: NSView?
    private var appObserver: NSObjectProtocol?

    private init() {
        appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.hideAll() }
        }
    }

    private func ensurePanel() -> (NSPanel, NSTextField) {
        if let panel, let label { return (panel, label) }

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 6
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor

        let text = NSTextField(labelWithString: "")
        text.font = .systemFont(ofSize: 12, weight: .medium)
        text.textColor = .labelColor
        text.alignment = .center
        text.lineBreakMode = .byTruncatingTail
        text.usesSingleLineMode = true
        text.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            text.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            text.topAnchor.constraint(equalTo: effect.topAnchor, constant: 5),
            text.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -5),
        ])

        let p = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = effect

        self.panel = p
        self.label = text
        return (p, text)
    }

    func show(_ text: String, anchor: NSView) {
        guard !text.isEmpty, let window = anchor.window else { return }
        let (panel, label) = ensurePanel()
        currentAnchor = anchor
        label.stringValue = text

        let fitted = label.sizeThatFits(NSSize(width: 420, height: 30))
        let size = NSSize(width: ceil(fitted.width) + 20, height: ceil(fitted.height) + 10)

        let anchorRectInWindow = anchor.convert(anchor.bounds, to: nil)
        let anchorScreenRect = window.convertToScreen(anchorRectInWindow)

        var x = anchorScreenRect.midX - size.width / 2
        var y = anchorScreenRect.minY - size.height - 6

        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            x = max(visible.minX + 8, min(x, visible.maxX - size.width - 8))
            if y < visible.minY + 8 {
                y = anchorScreenRect.maxY + 6
            }
        }

        panel.setFrame(NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size), display: true)
        panel.orderFront(nil)
    }

    func update(_ text: String, anchor: NSView) {
        guard currentAnchor === anchor else { return }
        show(text, anchor: anchor)
    }

    func hide(for anchor: NSView) {
        guard currentAnchor === anchor else { return }
        hideAll()
    }

    func hideAll() {
        currentAnchor = nil
        panel?.orderOut(nil)
    }
}

private final class TooltipTrackingView: NSView {
    var text: String = ""
    private var tracking: NSTrackingArea?
    private var isHovered = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        InstantTooltipController.shared.show(text, anchor: self)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        InstantTooltipController.shared.hide(for: self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isHovered {
            isHovered = false
            InstantTooltipController.shared.hide(for: self)
        }
    }

    func refreshIfHovered() {
        guard isHovered else { return }
        InstantTooltipController.shared.update(text, anchor: self)
    }
}

private struct InstantTooltipAnchor: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> TooltipTrackingView {
        let view = TooltipTrackingView()
        view.text = text
        return view
    }

    func updateNSView(_ nsView: TooltipTrackingView, context: Context) {
        nsView.text = text
        nsView.refreshIfHovered()
    }
}

extension View {
    func instantTooltip(_ text: String) -> some View {
        overlay(InstantTooltipAnchor(text: text))
    }
}
