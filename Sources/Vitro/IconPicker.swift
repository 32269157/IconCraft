import AppKit

/// The question which of an app's icons to import: a menu of their names, each with its picture, and the chosen one
/// shown larger above it.
final class IconPicker: NSStackView {
    private let pictures: [CGImage?]
    private let preview = NSImageView()
    private let menuButton = NSPopUpButton()

    var selected: Int { max(menuButton.indexOfSelectedItem, 0) }

    init(_ icons: [(name: String, picture: CGImage?)], selected: Int) {
        pictures = icons.map(\.picture)
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 136))
        for icon in icons {
            // Added to the menu itself: the button's addItem(withTitle:) drops an earlier item of the same title.
            let item = NSMenuItem(title: icon.name, action: nil, keyEquivalent: "")
            item.image = icon.picture.map { NSImage(cgImage: $0, size: NSSize(width: 18, height: 18)) }
            menuButton.menu?.addItem(item)
        }
        menuButton.selectItem(at: selected)
        menuButton.target = self
        menuButton.action = #selector(show)
        preview.imageScaling = .scaleProportionallyUpOrDown
        orientation = .vertical
        spacing = 12
        addArrangedSubview(preview)
        addArrangedSubview(menuButton)
        NSLayoutConstraint.activate([
            preview.widthAnchor.constraint(equalToConstant: 96), preview.heightAnchor.constraint(equalToConstant: 96),
            menuButton.widthAnchor.constraint(equalToConstant: 260),
        ])
        show()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func show() {
        preview.image = pictures[selected].map { NSImage(cgImage: $0, size: NSSize(width: 96, height: 96)) }
        preview.setAccessibilityLabel(menuButton.titleOfSelectedItem)
    }
}
