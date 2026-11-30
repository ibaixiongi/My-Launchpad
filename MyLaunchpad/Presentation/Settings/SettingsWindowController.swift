import AppKit
import Combine
import Carbon.HIToolbox
import SharedCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSWindowController, SettingsPresenting {
    init(layoutCoordinator: LaunchpadLayoutCoordinator, integration: SystemIntegrationController) {
        let hostingController = NSHostingController(
            rootView: LayoutSettingsView(layoutCoordinator: layoutCoordinator, integration: integration)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "My Launchpad 设置"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 610, height: 610))
        window.minSize = NSSize(width: 480, height: 460)
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func showSettings() {
        guard let window else { return }
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@MainActor
private final class LayoutSettingsViewModel: ObservableObject {
    @Published var draft: LaunchpadSettings
    @Published var hiddenApps: [AppRecord] = []
    @Published var requestedLogin: Bool?
    @Published var feedback = ""
    @Published var automaticCount = 0
    @Published var busy = false
    let coordinator: LaunchpadLayoutCoordinator
    let integration: SystemIntegrationController
    private var baseline: LaunchpadSettings

    init(coordinator: LaunchpadLayoutCoordinator, integration: SystemIntegrationController) {
        self.integration = integration
        self.coordinator = coordinator
        draft = coordinator.state.settings
        baseline = coordinator.state.settings
        refresh(coordinator.state)
        coordinator.observe { [weak self] state in self?.refresh(state) }
    }

    private func refresh(_ state: LaunchpadState) {
        if let warning = coordinator.snapshotWarning { feedback = warning }
        hiddenApps = state.apps.filter { $0.organizationState == .hidden }
        if baseline != state.settings {
            baseline = state.settings
            draft = baseline
        }
        automaticCount = state.snapshots.filter { $0.reason == .automatic && $0.isValid }.count
    }

    func apply(confirmShortcut: Bool = false) {
        var settings = draft
        let choice = requestedLogin
        if let choice { settings.launchHelperAtLogin = choice }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await integration.apply(settings, to: coordinator, confirmShortcut: confirmShortcut, loginChoice: choice)
                requestedLogin = nil
                feedback = coordinator.snapshotWarning ?? "设置已保存。"
            } catch { feedback = error.localizedDescription }
        }
    }

    func perform(_ message: String, _ action: () throws -> Void) {
        do {
            try action()
            feedback = coordinator.snapshotWarning ?? message
        } catch { feedback = "操作失败。\(error.localizedDescription)" }
    }

    func transfer(importing: Bool) {
        let panel: NSSavePanel
        if importing {
            let open = NSOpenPanel()
            open.canChooseDirectories = false
            panel = open
        } else {
            panel = NSSavePanel()
            panel.nameFieldStringValue = "My Launchpad.json"
        }
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if importing && !confirm("导入并替换当前配置？", "将先验证文件并备份当前配置，再替换布局、设置和整理信息。") { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                if importing {
                    try await coordinator.importConfiguration(from: url)
                    draft = coordinator.state.settings
                    feedback = coordinator.snapshotWarning ?? "配置已导入。"
                } else {
                    try await coordinator.export(to: url)
                    feedback = "配置已导出。"
                }
            } catch { feedback = "操作失败。\(error.localizedDescription)" }
        }
    }

    func reset(all: Bool) {
        let title = all ? "恢复全部默认设置" : "重置布局"
        let summary = all
            ? "备份后重建 7×5 布局，重新排列所有应用，清除文件夹、自定义名称、别名、标签及隐藏状态，恢复全部偏好和引导状态。已有备份会保留。"
            : "备份后重建 7×5 页面，解散文件夹并重新排列已放置的应用。保留应用名称、别名、应用标签、隐藏与未整理状态及其他偏好。"
        guard confirm(title + "？", summary) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try coordinator.reset(allDefaults: all)
                draft = coordinator.state.settings
                if all { try await integration.setLogin(false) }
                feedback = coordinator.snapshotWarning ?? "已完成" + title + "。"
            } catch { feedback = error.localizedDescription }
        }
    }

    private func confirm(_ title: String, _ summary: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = summary
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "确认")
        return alert.runModal() == .alertSecondButtonReturn
    }
}

private struct LayoutSettingsView: View {
    @ObservedObject private var integration: SystemIntegrationController
    @StateObject private var model: LayoutSettingsViewModel

    @MainActor
    init(layoutCoordinator: LaunchpadLayoutCoordinator, integration: SystemIntegrationController) {
        self.integration = integration
        _model = StateObject(wrappedValue: LayoutSettingsViewModel(coordinator: layoutCoordinator, integration: integration))
    }

    var body: some View {
        VStack(alignment: .leading) {
            Text("设置").font(.largeTitle.bold()).accessibilityIdentifier("settings.title")
            TabView {
                Form {
                    Stepper("列数  \(model.draft.columns)", value: $model.draft.columns, in: 3...16)
                    Stepper("行数  \(model.draft.rows)", value: $model.draft.rows, in: 2...10)
                    slider("图标大小", $model.draft.iconSize, 16...192)
                    slider("水平间距", $model.draft.horizontalSpacing, 0...128)
                    slider("垂直间距", $model.draft.verticalSpacing, 0...128)
                    Toggle("显示页面名称", isOn: $model.draft.showsPageNames)
                    Toggle("显示应用名称", isOn: $model.draft.showsLabels).accessibilityIdentifier("settings.labels")
                    slider("名称字号", $model.draft.labelFontSize, 8...36)
                    ColorPicker("名称颜色", selection: color($model.draft.labelColor))
                }.tabItem { Text("布局与文字") }
                Form {
                    Picker("外观", selection: $model.draft.appearanceMode) {
                        Text("跟随系统").tag(AppearanceMode.system)
                        Text("浅色").tag(AppearanceMode.light)
                        Text("深色").tag(AppearanceMode.dark)
                    }
                    slider("壁纸模糊", $model.draft.blurIntensity, 0...1)
                    slider("背景亮度", $model.draft.backgroundBrightness, 0...1)
                    ColorPicker("色彩遮罩", selection: color($model.draft.backgroundTint))
                    Toggle("显示设置齿轮", isOn: $model.draft.showsSettingsGear)
                    slider("动画速度", $model.draft.animationSpeed, 0.5...2)
                    Toggle("减少动态效果", isOn: $model.draft.reduceMotion)
                }.tabItem { Text("外观与动画") }
                Form {
                    LabeledContent("全局快捷键") { ShortcutRecorder(value: $model.draft.globalShortcut).frame(width: 215, height: 30) }
                    Button("应用并验证快捷键") { model.apply(confirmShortcut: true) }
                    Toggle("登录时启动后台助手", isOn: Binding(
                        get: { model.requestedLogin ?? (integration.status == .enabled || integration.status == .requiresApproval) },
                        set: { model.requestedLogin = $0 }
                    ))
                    Text(integration.statusText).font(.caption)
                    if !integration.shortcutFeedback.isEmpty { Text(integration.shortcutFeedback).font(.caption) }
                    Text("助手仅接收所选组合键，不读取布局。部分非独占快捷键冲突需实际按键确认。").font(.caption)
                    Button("前往系统设置 · 登录项") { integration.openSettings() }
                }.tabItem { Text("快捷键与启动") }
                Form {
                    LabeledContent("有效自动快照", value: "\(model.automaticCount) / 5")
                    HStack {
                        Button("导出 JSON…") { model.transfer(importing: false) }
                        Button("导入 JSON…") { model.transfer(importing: true) }
                    }
                    Button("重置布局…") { model.reset(all: false) }
                    Button("恢复全部默认设置…") { model.reset(all: true) }
                    Menu("隐藏的应用（\(model.hiddenApps.count)）") {
                        ForEach(model.hiddenApps) { app in
                            Button("恢复“\(app.customDisplayName ?? app.localizedName)”到未整理区") {
                                model.perform("应用已恢复。") { try model.coordinator.organize(.restore(app.id)) }
                            }
                        }
                    }.disabled(model.hiddenApps.isEmpty)
                }.tabItem { Text("数据") }
            }.formStyle(.grouped)
            HStack {
                Text(model.feedback).font(.caption)
                Spacer()
                Button("应用设置") { model.apply() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).disabled(model.busy)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range, step: range.upperBound <= 2 ? 0.05 : 1)
            Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))))
                .monospacedDigit().frame(width: 40)
        }
    }

    private func color(_ value: Binding<CodableColor>) -> Binding<Color> {
        Binding {
            let c = value.wrappedValue
            return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
        } set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            value.wrappedValue = CodableColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: c.alphaComponent)
        }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var value: ShortcutConfiguration
    func makeNSView(context: Context) -> RecordingButton { RecordingButton() }
    func updateNSView(_ button: RecordingButton, context: Context) {
        let mods = value.modifiers
        button.savedTitle = [(ShortcutModifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { mods.contains($0.0) }.map(\.1).joined() + Self.keyName(value.keyCode)
        if !button.recording { button.title = button.savedTitle }
        button.changed = { value = $0 }
    }

    private static func keyName(_ code: UInt32) -> String {
        let special: [UInt32: String] = [36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 117: "⌦",
                                        123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let name = special[code] { return name }
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "键码 \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return "键码 \(code)" }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0
        var count = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKey, chars.count, &count, &chars)
        guard status == noErr, count > 0 else { return "键码 \(code)" }
        return String(utf16CodeUnits: chars, count: count).uppercased()
    }

    final class RecordingButton: NSButton {
        var changed: ((ShortcutConfiguration) -> Void)?
        var savedTitle = ""
        var recording = false
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            recording = true
            title = "请按组合键，Esc 取消"
        }
        override func resignFirstResponder() -> Bool {
            recording = false
            title = savedTitle
            return super.resignFirstResponder()
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }
        override func keyDown(with event: NSEvent) {
            guard recording else { return super.keyDown(with: event) }
            if event.keyCode != 53 {
                var mods: ShortcutModifiers = []
                if event.modifierFlags.contains(.control) { mods.insert(.control) }
                if event.modifierFlags.contains(.option) { mods.insert(.option) }
                if event.modifierFlags.contains(.shift) { mods.insert(.shift) }
                if event.modifierFlags.contains(.command) { mods.insert(.command) }
                guard !mods.isEmpty else { NSSound.beep(); return }
                changed?(ShortcutConfiguration(keyCode: UInt32(event.keyCode), modifiers: mods))
            }
            recording = false
            title = savedTitle
        }
    }
}
