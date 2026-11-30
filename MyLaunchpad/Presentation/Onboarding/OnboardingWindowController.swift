import AppKit
import SharedCore
import SwiftUI
import UniformTypeIdentifiers

enum OnboardingStep: Int {
    case entry = 0, shortcut = 101, login, approval, scan, layout

    var nextVersion: Int {
        switch self {
        case .entry: return Self.shortcut.rawValue
        case .layout: return 1
        default: return rawValue + 1
        }
    }
}

@MainActor
final class OnboardingWindowController: NSWindowController {
    init(step: OnboardingStep, layout: LaunchpadLayoutCoordinator, integration: SystemIntegrationController,
         scan: @escaping () async throws -> Void, finish: @escaping () -> Void) {
        let view = OnboardingView(layout: layout, integration: integration, scan: scan, finish: finish,
                                  step: step, shortcut: layout.state.settings.globalShortcut,
                                  login: integration.status == .enabled || integration.status == .requiresApproval)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "My Launchpad 首次设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

private struct OnboardingView: View {
    let layout: LaunchpadLayoutCoordinator
    @ObservedObject var integration: SystemIntegrationController
    let scan: () async throws -> Void
    let finish: () -> Void
    @State var step: OnboardingStep
    @State var shortcut: ShortcutConfiguration
    @State var login: Bool
    @State private var feedback = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .entry:
                Text("从 Dock 打开启动台").font(.title)
                Text("将 My Launchpad 拖入 Dock，或在它的 Dock 菜单中选择“选项 → 在 Dock 中保留”。点按图标可打开或关闭启动台，右键可进入设置。")
            case .shortcut:
                Text("选择全局快捷键").font(.title)
                Text("确认后，后台助手会在本次登录期间响应这个组合键。")
                ShortcutRecorder(value: $shortcut).frame(width: 220, height: 30)
            case .login:
                Text("登录启动").font(.title)
                Toggle("登录后自动启动后台助手", isOn: $login)
                Text("助手只接收所选快捷键，不读取布局。macOS 可能要求批准后台 App 活动。稍后也可以从 Dock 进入设置。")
            case .approval:
                Text("后台 App 活动").font(.title)
                Text(integration.statusText)
                Text("使用快捷键无需授予辅助功能或输入监控权限。")
                Button("前往系统设置 · 登录项") { integration.openSettings() }
            case .scan:
                Text("扫描已安装的应用").font(.title)
                Text("扫描系统、公共和个人的应用程序目录。已有布局会保留。")
            case .layout:
                Text("选择布局").font(.title)
                Text("新配置会按应用名称生成推荐布局。已有配置会保留当前排列。导入 JSON 将先备份，再替换当前配置。")
                Button("从配置文件导入…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    advance(importURL: url)
                }
            }
            Spacer()
            if !feedback.isEmpty { Text(feedback).foregroundStyle(.secondary) }
            HStack {
                if step != .entry {
                    Button("重新开始") { move(to: .entry) }
                }
                Spacer()
                if step == .shortcut || step == .login {
                    Button("稍后设置") { advance(skip: true) }
                }
                Button(step == .layout ? "使用当前或推荐布局" : step == .scan ? "开始扫描" : "继续") {
                    advance()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 490, height: 265).disabled(busy)
    }

    private func move(to newStep: OnboardingStep) {
        do {
            var settings = layout.state.settings
            settings.onboardingVersion = newStep.rawValue
            try layout.applySettings(settings)
            step = newStep
            feedback = ""
        } catch { feedback = error.localizedDescription }
    }

    private func advance(skip: Bool = false, importURL: URL? = nil) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                if step == .scan { try await scan() }
                if let importURL { try await layout.importConfiguration(from: importURL) }
                var settings = layout.state.settings
                settings.onboardingVersion = step.nextVersion
                if step == .shortcut && !skip { settings.globalShortcut = shortcut }
                if step == .login && !skip { settings.launchHelperAtLogin = login }
                try await integration.apply(settings, to: layout, confirmShortcut: step == .shortcut && !skip,
                                            loginChoice: step == .login && !skip ? login : nil)
                feedback = ""
                if let next = OnboardingStep(rawValue: settings.onboardingVersion) {
                    step = next
                } else { finish() }
            } catch { feedback = error.localizedDescription }
        }
    }
}
