//
//  ToastView.swift
//  Editorio
//
//  A short message at the bottom of the window that leaves by itself. It never
//  takes focus or clicks, and VoiceOver reads it out.
//

import Cocoa

final class ToastView: NSView {
    private static let identifier = NSUserInterfaceItemIdentifier("EditorioToast")
    let label = NSTextField(wrappingLabelWithString: "")

    static func show(_ message: String, in window: NSWindow?, seconds: TimeInterval? = nil) {
        guard let window, let content = window.contentView, !message.isEmpty else { return }
        content.subviews.filter { $0.identifier == identifier }.forEach { $0.removeFromSuperview() }
        let toast = ToastView(message: message)
        content.addSubview(toast, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -40),
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 20)
        ])
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        let duration = seconds ?? min(8, max(2.5, Double(message.count) / 18))
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak toast] in toast?.leave() }
    }

    init(message: String) {
        super.init(frame: .zero)
        identifier = Self.identifier
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        let theme = ThemeManager.shared.currentTheme
        layer?.backgroundColor = theme.textColor.withAlphaComponent(0.92).cgColor
        layer?.cornerRadius = 10
        label.stringValue = message
        label.font = .systemFont(ofSize: 13)
        label.textColor = theme.backgroundColor
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func leave() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return removeFromSuperview() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in self?.removeFromSuperview() })
    }
}
