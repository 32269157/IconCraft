import AppKit

/// The question which of an app's icons to import: a menu of their names, each with its picture (left out for a single
/// icon), and the chosen one shown larger above it. Flat icons bring a checkbox for the system's Liquid Glass.
final class IconPicker: NSStackView {
    private let icons: [(name: String, picture: CGImage?, flat: Bool)]
    private let glassPicture: (Int) -> CGImage?   // an icon with its system's glass; nil when it stays flat
    private var glassPictures: [Int: CGImage?] = [:]
    private let preview = NSImageView()
    private let menuButton = NSPopUpButton()
    private let glassBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let system: String

    /// Whether glass is wanted for the icons that can have it; choosing one that can't leaves it as it is.
    private(set) var wantsGlass = true

    var selected: Int { max(menuButton.indexOfSelectedItem, 0) }

    /// `system`: whose glass it is, as the checkbox names it (iOS); nil when no icon is flat.
    init(_ icons: [(name: String, picture: CGImage?, flat: Bool)], selected: Int, system: String?, glassPicture: @escaping (Int) -> CGImage?) {
        self.icons = icons
        self.glassPicture = glassPicture
        self.system = system ?? ""
        super.init(frame: .zero)
        for icon in icons {
            // Added to the menu itself: the button's addItem(withTitle:) drops an earlier item of the same title.
            let item = NSMenuItem(title: icon.name, action: nil, keyEquivalent: "")
            item.image = icon.picture.map { NSImage(cgImage: $0, size: NSSize(width: 18, height: 18)) }
            menuButton.menu?.addItem(item)
        }
        menuButton.selectItem(at: selected)
        menuButton.target = self
        menuButton.action = #selector(show)
        glassBox.title = "Apply Liquid Glass as \(self.system) does"
        glassBox.target = self
        glassBox.action = #selector(toggleGlass)
        preview.imageScaling = .scaleProportionallyUpOrDown
        orientation = .vertical
        spacing = 12
        addArrangedSubview(preview)
        if icons.count > 1 { addArrangedSubview(menuButton) }
        if system != nil { addArrangedSubview(glassBox) }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 260),
            preview.widthAnchor.constraint(equalToConstant: 96), preview.heightAnchor.constraint(equalToConstant: 96),
        ])
        if icons.count > 1 { menuButton.widthAnchor.constraint(equalToConstant: 260).isActive = true }
        frame.size = fittingSize
        show()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggleGlass() {
        wantsGlass = glassBox.state == .on
        show()
    }

    @objc private func show() {
        let icon = icons[selected]
        if icon.flat, glassPictures[selected] == nil { glassPictures[selected] = .some(glassPicture(selected)) }
        let glass = glassPictures[selected] ?? nil
        glassBox.isEnabled = glass != nil
        glassBox.state = glass != nil && wantsGlass ? .on : .off
        glassBox.toolTip = glass != nil ? nil : icon.flat ? "\(system) keeps this icon flat" : "This icon has its own layers"
        preview.image = (wantsGlass ? glass ?? icon.picture : icon.picture).map { NSImage(cgImage: $0, size: NSSize(width: 96, height: 96)) }
        preview.setAccessibilityLabel(icon.name)
    }
}
