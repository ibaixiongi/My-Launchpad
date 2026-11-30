import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SharedCore

struct LoginItemStatusReader {
    static let helperBundleIdentifier = "org.mylaunchpad.MyLaunchpad.Helper"

    var status: SMAppService.Status {
        SMAppService.loginItem(identifier: Self.helperBundleIdentifier).status
    }
}

@MainActor
protocol LoginItemManaging {
    var status: SMAppService.Status { get }
    func setEnabled(_ enabled: Bool) async throws
    func openSettings()
}

extension LoginItemStatusReader: LoginItemManaging {
    func setEnabled(_ enabled: Bool) async throws {
        let service = SMAppService.loginItem(identifier: Self.helperBundleIdentifier)
        if enabled {
            if service.status == .notRegistered || service.status == .notFound { try service.register() }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try await service.unregister()
        }
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

enum ShortcutSetupError: LocalizedError {
    case conflict, unavailable, timeout
    var errorDescription: String? {
        switch self {
        case .conflict: return "这个快捷键已被占用，请重新录制。"
        case .unavailable: return "后台助手不可用。你仍可使用 Dock 打开启动台。"
        case .timeout: return "后台助手未确认快捷键。请检查登录项状态后重试。"
        }
    }
}

@MainActor
final class SystemIntegrationController: ObservableObject {
    private let loginItem: LoginItemManaging
    let isolated: Bool
    @Published private(set) var shortcutFeedback = ""
    @Published private(set) var status: SMAppService.Status = .notRegistered

    init(loginItem: LoginItemManaging = LoginItemStatusReader(), isolated: Bool) {
        self.loginItem = loginItem
        self.isolated = isolated
        refresh()
    }

    func refresh() {
        guard !isolated else { return }
        status = loginItem.status
        guard let url = try? IntegrationFileLocation.shortcutConfigurationURL(),
              let data = try? Data(contentsOf: url),
              let request = try? JSONDecoder().decode(ShortcutRegistrationRequest.self, from: data),
              let result = try? Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent(ShortcutRegistrationReceipt.filename)),
              let receipt = try? JSONDecoder().decode(ShortcutRegistrationReceipt.self, from: result),
              receipt.requestID == request.requestID else { shortcutFeedback = ""; return }
        switch receipt.status {
        case noErr: shortcutFeedback = ""
        case OSStatus(eventHotKeyExistsErr): shortcutFeedback = ShortcutSetupError.conflict.localizedDescription
        default: shortcutFeedback = ShortcutSetupError.unavailable.localizedDescription
        }
    }

    var statusText: String {
        switch status {
        case .enabled: return "后台助手已获准在登录后启动。"
        case .requiresApproval: return "登录启动等待批准或已被撤销。可在系统设置的后台 App 活动中允许助手，Dock 入口仍可使用。"
        case .notRegistered: return "后台助手未设置为登录启动。"
        case .notFound where hasEmbeddedHelper: return "后台助手尚未注册，可在此启用登录启动。"
        default: return "系统无法使用此登录项。请检查应用安装位置，或使用 Dock。"
        }
    }

    func openSettings() { if !isolated { loginItem.openSettings() } }

    private var helperURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/My Launchpad Helper.app")
    }

    private var hasEmbeddedHelper: Bool {
        guard let bundle = Bundle(url: helperURL),
              bundle.bundleIdentifier == LoginItemStatusReader.helperBundleIdentifier,
              let executable = bundle.executableURL else { return false }
        return FileManager.default.isExecutableFile(atPath: executable.path)
    }

    func setLogin(_ enabled: Bool) async throws {
        if isolated { status = enabled ? .enabled : .notRegistered; return }
        defer { refresh() }
        guard !enabled || hasEmbeddedHelper else { throw ShortcutSetupError.unavailable }
        if enabled && LoginItemAvailability(status: loginItem.status, hasBundledExecutable: hasEmbeddedHelper) == .unregistered {
            // Give launchd sole ownership when promoting the current-session listener.
            let sameBundle = NSRunningApplication.runningApplications(withBundleIdentifier: LoginItemStatusReader.helperBundleIdentifier)
                .filter { $0.bundleURL?.resolvingSymlinksInPath().path == helperURL.resolvingSymlinksInPath().path }
            for helper in sameBundle {
                guard helper.terminate() else { throw ShortcutSetupError.unavailable }
                for _ in 0..<60 where !helper.isTerminated {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard helper.isTerminated else { throw ShortcutSetupError.timeout }
            }
        }
        try await loginItem.setEnabled(enabled)
    }

    func publish(_ configuration: ShortcutConfiguration) throws {
        guard !isolated else { return }
        try AtomicShortcutConfigurationWriter(destinationURL: IntegrationFileLocation.shortcutConfigurationURL()).write(configuration)
    }

    // Repair an interrupted settings change or an imported shortcut without registering a login item.
    func reconcileShortcut(_ configuration: ShortcutConfiguration) {
        guard !isolated else { return }
        do {
            let url = try IntegrationFileLocation.shortcutConfigurationURL()
            if let data = try? Data(contentsOf: url),
               let previous = try? JSONDecoder().decode(ShortcutRegistrationRequest.self, from: data),
               previous.configuration == configuration { return }
            try publish(configuration)
        } catch { shortcutFeedback = "快捷键配置无法写入，请检查应用支持目录后重试。" }
    }

    /// A current-session helper can be launched after explicit shortcut setup. A denied
    /// background item is never relaunched through Workspace to bypass system approval.
    func activateShortcut(_ configuration: ShortcutConfiguration) async throws {
        guard !isolated else { return }
        refresh()
        let availability = LoginItemAvailability(status: status, hasBundledExecutable: hasEmbeddedHelper)
        guard availability == .managed || availability == .unregistered else { throw ShortcutSetupError.unavailable }
        let url = try IntegrationFileLocation.shortcutConfigurationURL()
        let id = try AtomicShortcutConfigurationWriter(destinationURL: url).write(configuration)
        if availability == .unregistered {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: helperURL, configuration: options)
        }
        let receiptURL = url.deletingLastPathComponent().appendingPathComponent(ShortcutRegistrationReceipt.filename)
        for _ in 0..<100 {
            if let data = try? Data(contentsOf: receiptURL),
               let receipt = try? JSONDecoder().decode(ShortcutRegistrationReceipt.self, from: data),
               receipt.requestID == id {
                switch receipt.status {
                case noErr: return
                case OSStatus(eventHotKeyExistsErr): throw ShortcutSetupError.conflict
                default: throw ShortcutSetupError.unavailable
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ShortcutSetupError.timeout
    }
}

extension SystemIntegrationController {
    func apply(_ settings: LaunchpadSettings, to layout: LaunchpadLayoutCoordinator,
               confirmShortcut: Bool = false, loginChoice: Bool? = nil) async throws {
        try settings.validate()
        let old = layout.state.settings
        let updateShortcut = confirmShortcut || settings.globalShortcut != old.globalShortcut
        refresh()
        let wasRegistered = status == .enabled || status == .requiresApproval
        var changedLogin = false
        do {
            if let loginChoice, wasRegistered != loginChoice {
                try publish(settings.globalShortcut)
                try await setLogin(loginChoice)
                changedLogin = true
            }
            if updateShortcut || (changedLogin && loginChoice == true && status == .enabled) {
                try await activateShortcut(settings.globalShortcut)
            }
            try layout.applySettings(settings)
        } catch {
            if changedLogin { try await setLogin(wasRegistered) }
            if updateShortcut || changedLogin { try publish(old.globalShortcut) }
            throw error
        }
    }
}
