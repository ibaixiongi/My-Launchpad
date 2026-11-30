import AppKit
import SharedCore

enum OrganizationScope: Equatable {
    case folder(UUID), tag(UUID), drawer
}

enum FolderIconPreview {
    static func members(of folderID: UUID, in state: LaunchpadState) -> [AppRecord] {
        let slots = state.folderSlots.filter { $0.folderID == folderID }.sorted { $0.slotIndex < $1.slotIndex }
        return slots.prefix(9).compactMap { slot in state.apps.first { $0.id == slot.appID } }
    }

    @MainActor
    static func load(members: [AppRecord], side: CGFloat, cache: ApplicationIconCaching?,
                     apply: @escaping (NSImage) -> Void) -> [Task<Void, Never>] {
        var icons = members.map {
            NSImage(systemSymbolName: $0.availability == .available ? "app.fill" : "questionmark.app",
                    accessibilityDescription: nil)
        }
        var tasks: [Task<Void, Never>] = []
        var collectingCachedIcons = true
        for (index, app) in members.enumerated() {
            if let task = cache?.loadIcon(for: app, apply: { image in
                icons[index] = image
                if !collectingCachedIcons { apply(imageGrid(icons, side: side)) }
            }) {
                tasks.append(task)
            }
        }
        collectingCachedIcons = false
        apply(imageGrid(icons, side: side))
        return tasks
    }

    private static func imageGrid(_ icons: [NSImage?], side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            let unit = bounds.width / 100
            NSColor.white.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 20 * unit, yRadius: 20 * unit).fill()
            for (index, icon) in icons.enumerated() {
                guard let icon, icon.size.width > 0, icon.size.height > 0 else { continue }
                let centerX = CGFloat(22 + (index % 3) * 28) * unit
                let centerY = CGFloat(78 - (index / 3) * 28) * unit
                let scale = 25 * unit / max(icon.size.width, icon.size.height)
                let width = icon.size.width * scale
                let height = icon.size.height * scale
                let frame = NSRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
                icon.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
    }
}

@MainActor
final class ActionButton: NSButton {
    var perform: (() -> Void)?
    convenience init(_ label: String, action: @escaping () -> Void) {
        self.init(title: label, target: nil, action: nil)
        perform = action
        target = self
        self.action = #selector(invoke)
    }
    @objc private func invoke() { perform?() }
}

@MainActor
private final class MenuActionDispatcher: NSObject {
    static let shared = MenuActionDispatcher()

    @objc func performMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }
}

@MainActor
final class ActionMenuItem: NSMenuItem {
    convenience init(_ label: String, action: @escaping () -> Void) {
        self.init(title: label, action: #selector(MenuActionDispatcher.performMenuAction(_:)), keyEquivalent: "")
        target = MenuActionDispatcher.shared
        representedObject = action
        setAccessibilityIdentifier(label)
    }
}

@MainActor
final class OrganizationPanel: NSVisualEffectView {
    static let columns = 4
    static let capacity = 12
    let scope: OrganizationScope
    var page = 0
    var selected: Int?
    var cells: [Int: NSButton] = [:]
    var items: [Int: OrganizationItem] = [:]
    var pageCount = 1
    var onPage: ((Int) -> Void)?
    var onActivate: ((OrganizationItem) -> Void)?
    var pageButtons: [Int: NSButton] = [:]

    init(scope: OrganizationScope, frame: NSRect) {
        self.scope = scope
        super.init(frame: frame)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { nil }

    func animateOpening(policy: LauncherMotionPolicy) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = policy.duration(for: 0.18)
        layer?.add(fade, forKey: "folder.open.opacity")
        guard policy.usesSpatialMotion else { return }
        let expand = CABasicAnimation(keyPath: "transform.scale")
        expand.fromValue = 0.94
        expand.toValue = 1
        expand.duration = fade.duration
        expand.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(expand, forKey: "folder.open.scale")
    }

    private var iconTasks: [Task<Void, Never>] = []

    deinit { iconTasks.forEach { $0.cancel() } }

    func render(_ snapshot: LaunchpadState, iconCache: ApplicationIconCaching?, headerAction: @escaping () -> Void) {
        iconTasks.forEach { $0.cancel() }
        iconTasks.removeAll()
        subviews.forEach { $0.removeFromSuperview() }
        cells = [:]
        pageButtons = [:]
        let title: String
        var actionTitle: String?
        switch scope {
        case let .folder(id):
            title = snapshot.folders.first { $0.id == id }?.name ?? "文件夹"
            actionTitle = "重命名"
            items = Dictionary(uniqueKeysWithValues: snapshot.folderSlots.filter { $0.folderID == id }.map { ($0.slotIndex, .app($0.appID)) })
        case .drawer:
            title = "未整理"
            actionTitle = snapshot.unorganizedApps.isEmpty ? nil : "全部自动排列"
            items = Dictionary(uniqueKeysWithValues: snapshot.unorganizedApps.enumerated().map { ($0.offset, .app($0.element.id)) })
        case let .tag(id):
            title = snapshot.tags.first { $0.id == id }?.name ?? "标签"
            items = Dictionary(uniqueKeysWithValues: snapshot.items(for: id).enumerated().map { ($0.offset, $0.element) })
        }
        pageCount = (items.keys.max() ?? 0) / Self.capacity + 1
        page = min(page, pageCount - 1)
        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: 19)
        heading.frame = NSRect(x: 18, y: bounds.height - 42, width: bounds.width - 150, height: 28)
        addSubview(heading)
        if let actionTitle {
            let button = ActionButton(actionTitle, action: headerAction)
            button.frame = NSRect(x: bounds.width - 124, y: bounds.height - 44, width: 112, height: 32)
            addSubview(button)
        }
        if items.isEmpty {
            let empty = NSTextField(labelWithString: "没有应用")
            empty.alignment = .center
            empty.frame = NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 22)
            addSubview(empty)
        }
        let width = (bounds.width - 24) / CGFloat(Self.columns)
        let height = (bounds.height - 100) / 3
        for offset in 0..<Self.capacity {
            let index = page * Self.capacity + offset
            let cell = NSButton()
            cell.frame = NSRect(x: 12 + CGFloat(offset % Self.columns) * width,
                                y: bounds.height - 54 - CGFloat(offset / Self.columns + 1) * height,
                                width: width, height: height)
            cells[index] = cell
            guard let item = items[index] else { continue }
            let settings = snapshot.settings
            let labelHeight = settings.showsLabels ? ceil(NSFont.systemFont(ofSize: settings.labelFontSize).boundingRectForFont.height) : 0
            let iconSide = max(1, min(settings.iconSize, width - 8, height - labelHeight - 8))
            switch item {
            case let .app(id):
                guard let app = snapshot.apps.first(where: { $0.id == id }) else { continue }
                cell.title = app.customDisplayName ?? app.localizedName
                cell.image = NSImage(systemSymbolName: app.availability == .available ? "app" : "questionmark.app",
                                     accessibilityDescription: nil)
                if let task = iconCache?.loadIcon(for: app, apply: { [weak cell] image in
                    let size = image.size
                    guard size.width > 0, size.height > 0 else { return }
                    let scale = min(1, iconSide / max(size.width, size.height))
                    guard let sizedImage = image.copy() as? NSImage else { return }
                    sizedImage.size = NSSize(width: size.width * scale, height: size.height * scale)
                    cell?.image = sizedImage
                }) {
                    iconTasks.append(task)
                }
            case let .folder(id):
                cell.title = snapshot.folders.first { $0.id == id }?.name ?? "文件夹"
                iconTasks += FolderIconPreview.load(members: FolderIconPreview.members(of: id, in: snapshot),
                                                    side: iconSide, cache: iconCache) { [weak cell] image in
                    cell?.image = image
                }
            }
            let name = cell.title
            cell.setAccessibilityLabel(name)
            let color = settings.labelColor
            cell.attributedTitle = NSAttributedString(string: name, attributes: [
                .font: NSFont.systemFont(ofSize: settings.labelFontSize),
                .foregroundColor: NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
            ])
            cell.imageScaling = .scaleProportionallyDown
            cell.clipsToBounds = true
            cell.imagePosition = settings.showsLabels ? .imageAbove : .imageOnly
            cell.isBordered = false
            cell.focusRingType = .none
            cell.wantsLayer = true
            LauncherItemHighlight.apply(to: cell, selected: selected == index)
            cell.setAccessibilitySelected(selected == index)
            cell.tag = index
            cell.target = self
            cell.action = #selector(activate(_:))
            addSubview(cell)
        }
        let label = NSTextField(labelWithString: "\(page + 1) / \(pageCount)")
        label.frame = NSRect(x: bounds.midX - 35, y: 14, width: 70, height: 20)
        label.alignment = .center
        addSubview(label)
        for direction in [-1, 1] {
            let button = ActionButton(direction < 0 ? "‹" : "›") { [weak self] in self?.onPage?(direction) }
            button.frame = NSRect(x: bounds.midX + CGFloat(direction * 65) - 20, y: 8, width: 40, height: 32)
            button.isEnabled = (0..<pageCount).contains(page + direction)
            addSubview(button)
            pageButtons[direction] = button
        }
    }

    @objc private func activate(_ sender: NSButton) {
        if let item = items[sender.tag] { onActivate?(item) }
    }
}
