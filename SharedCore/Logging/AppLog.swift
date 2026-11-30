import OSLog

public enum AppLog {
    private static let subsystem = "org.mylaunchpad.MyLaunchpad"

    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    public static let ipc = Logger(subsystem: subsystem, category: "ipc")
    public static let helper = Logger(subsystem: subsystem, category: "helper")
    public static let discovery = Logger(subsystem: subsystem, category: "discovery")
    public static let persistence = Logger(subsystem: subsystem, category: "persistence")
    public static let iconCache = Logger(subsystem: subsystem, category: "icon-cache")
    public static let errors = Logger(subsystem: subsystem, category: "errors")
}

