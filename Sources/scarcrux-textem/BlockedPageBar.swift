import AppKit

/// Names a page Textem refused to load, so a stalled sign-in explains itself.
/// Sits along the top of the web view until dismissed.
final class BlockedPageBar: NSVisualEffectView {
    private let url: URL

    static func show(_ url: URL, host: String, over view: NSView) {
        view.subviews.compactMap { $0 as? BlockedPageBar }.forEach { $0.removeFromSuperview() }
        let bar = BlockedPageBar(url: url, host: host)
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            // Below the title bar, where the window buttons are.
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private init(url: URL, host: String) {
        self.url = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        material = .headerView
        blendingMode = .withinWindow
        let label = NSTextField(labelWithString: "Textem blocked a page on \(host).")
        // Keep the end of a long host visible: it says who owns the page.
        label.lineBreakMode = .byTruncatingHead
        label.toolTip = host
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let open = NSButton(title: "Open in Browser", target: self, action: #selector(openInBrowser))
        let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismissBar))
        let row = NSStackView(views: [label, NSView(), open, dismiss])
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func openInBrowser() {
        NSWorkspace.shared.open(url)
    }

    @objc private func dismissBar() {
        removeFromSuperview()
    }
}
