import AppKit
import Carbon.HIToolbox
import SharedCore

@MainActor
final class HelperApplicationDelegate: NSObject, NSApplicationDelegate {
    private var observer: ShortcutConfigurationInvalidationObserver?
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var active: ShortcutConfiguration?
    private var serial: UInt32 = 0
    private let signature: UInt32 = 0x4D4C5044

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let url = try HelperIntegrationFileLocation.shortcutConfigurationURL()
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard result == noErr else { return result }
                return MainActor.assumeIsolated {
                    let owner = Unmanaged<HelperApplicationDelegate>.fromOpaque(context).takeUnretainedValue()
                    guard owner.hotKey != nil, id.signature == owner.signature, id.id == owner.serial else {
                        return OSStatus(eventNotHandledErr)
                    }
                    MainApplicationLauncher().toggleLauncher { result in
                        if case .failure = result { AppLog.errors.error("Shortcut launcher request failed") }
                    }
                    return noErr
                }
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
            let observer = ShortcutConfigurationInvalidationObserver(reader: .init(sourceURL: url)) { [weak self] request in
                guard let self else { return }
                let outcome = self.register(request.configuration)
                if let id = request.requestID {
                    let receipt = ShortcutRegistrationReceipt(requestID: id, status: outcome)
                    do {
                        try JSONEncoder().encode(receipt).write(to: url.deletingLastPathComponent()
                            .appendingPathComponent(ShortcutRegistrationReceipt.filename), options: .atomic)
                    } catch { AppLog.errors.error("Could not acknowledge shortcut registration") }
                }
            }
            observer.didInvalidate = { [weak self] in self?.releaseHotKey() }
            self.observer = observer
            observer.start()
            observer.reloadAfterStartup()
        } catch { AppLog.errors.error("Helper integration storage unavailable") }
    }

    private func register(_ configuration: ShortcutConfiguration) -> OSStatus {
        guard handler != nil else { return OSStatus(eventInternalErr) }
        if active == configuration { return noErr }
        let flags: [(ShortcutModifiers, Int)] = [(.control, controlKey), (.option, optionKey),
                                                  (.shift, shiftKey), (.command, cmdKey)]
        let modifiers = flags.reduce(UInt32(0)) { configuration.modifiers.contains($1.0) ? $0 | UInt32($1.1) : $0 }
        let id = EventHotKeyID(signature: signature, id: serial &+ 1)
        var candidate: EventHotKeyRef?
        let status = RegisterEventHotKey(configuration.keyCode, modifiers, id, GetApplicationEventTarget(),
                                         UInt32(kEventHotKeyExclusive), &candidate)
        guard status == noErr else { return status }
        releaseHotKey()
        serial = id.id
        hotKey = candidate
        active = configuration
        return noErr
    }

    private func releaseHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        active = nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        releaseHotKey()
        if let handler { RemoveEventHandler(handler) }
    }
}
