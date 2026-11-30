import Foundation

public enum RecoverableAppError: LocalizedError, Equatable, Sendable {
    case integrationUnavailable
    case incompatibleIntegrationVersion(expected: Int, actual: Int)
    case applicationUnavailable(displayName: String)
    case applicationLaunchFailed(displayName: String)
    case operationFailed(context: String, recovery: String)

    public var severity: FailureSeverity {
        switch self {
        case .integrationUnavailable, .incompatibleIntegrationVersion:
            return .degraded
        case .applicationUnavailable, .applicationLaunchFailed, .operationFailed:
            return .recoverable
        }
    }

    public var recovery: RecoverySuggestion {
        switch self {
        case .integrationUnavailable:
            return RecoverySuggestion(
                title: "稍后重试",
                message: "Dock 入口仍可使用；请稍后重新启用后台助手。"
            )
        case .incompatibleIntegrationVersion:
            return RecoverySuggestion(
                title: "更新组件",
                message: "请使用同一版本的主程序和后台助手。"
            )
        case .applicationUnavailable:
            return RecoverySuggestion(
                title: "保留记录",
                message: "请确认应用仍已安装，或等待应用扫描完成后重试；现有布局和整理信息不会被删除。"
            )
        case .applicationLaunchFailed:
            return RecoverySuggestion(
                title: "稍后重试",
                message: "请确认应用可以从 Finder 正常打开后再试；现有布局和整理信息不会被删除。"
            )
        case let .operationFailed(_, recovery):
            return RecoverySuggestion(title: "恢复建议", message: recovery)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .integrationUnavailable:
            return "后台助手当前不可用。"
        case let .incompatibleIntegrationVersion(expected, actual):
            return "后台助手协议版本不兼容（需要 \(expected)，实际 \(actual)）。"
        case let .applicationUnavailable(displayName):
            return "找不到“\(displayName)”的可启动副本。"
        case let .applicationLaunchFailed(displayName):
            return "无法打开“\(displayName)”。"
        case let .operationFailed(context, _):
            return context
        }
    }

    public var recoverySuggestion: String? {
        recovery.message
    }
}

