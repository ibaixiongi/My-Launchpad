import AppKit
import Carbon.HIToolbox
import Foundation
import XCTest
import SharedCore

final class IPCHandshakeTests: XCTestCase {
    func testMainWriterInvalidatesAndHelperReloadsAcrossProcesses() throws {
        let productsDirectory = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let mainExecutable = productsDirectory
            .appendingPathComponent("My Launchpad.app", isDirectory: true)
            .appendingPathComponent("Contents/MacOS/My Launchpad", isDirectory: false)
        let helperExecutable = productsDirectory
            .appendingPathComponent("My Launchpad Helper.app", isDirectory: true)
            .appendingPathComponent("Contents/MacOS/My Launchpad Helper", isDirectory: false)

        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: mainExecutable.path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helperExecutable.path))

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MyLaunchpadIPC-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }

        let configurationURL = temporaryDirectory.appendingPathComponent("shortcut.json")
        let readyURL = temporaryDirectory.appendingPathComponent("ready")
        let acknowledgementURL = temporaryDirectory.appendingPathComponent("ack.json")

        let helperProcess = Process()
        helperProcess.executableURL = helperExecutable
        helperProcess.arguments = [
            "--phase1-observe-shortcut-invalidation",
            configurationURL.path,
            readyURL.path,
            acknowledgementURL.path,
        ]
        try helperProcess.run()
        defer {
            if helperProcess.isRunning {
                helperProcess.terminate()
                helperProcess.waitUntilExit()
            }
        }

        XCTAssertTrue(waitForFile(at: readyURL, timeout: 5))
        let runningHelper = NSRunningApplication(
            processIdentifier: helperProcess.processIdentifier
        )
        XCTAssertEqual(runningHelper?.activationPolicy, .prohibited)

        let helperBundle = try XCTUnwrap(
            Bundle(
                url: productsDirectory.appendingPathComponent(
                    "My Launchpad Helper.app",
                    isDirectory: true
                )
            )
        )
        XCTAssertEqual(helperBundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool, true)

        let mainProcess = Process()
        mainProcess.executableURL = mainExecutable
        mainProcess.arguments = [
            "--phase1-write-shortcut-configuration",
            configurationURL.path,
        ]
        try mainProcess.run()
        mainProcess.waitUntilExit()

        XCTAssertEqual(mainProcess.terminationStatus, 0)
        helperProcess.waitUntilExit()
        XCTAssertEqual(helperProcess.terminationStatus, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: acknowledgementURL.path))

        let acknowledgedData = try Data(contentsOf: acknowledgementURL)
        let acknowledgedConfiguration = try JSONDecoder().decode(
            ShortcutConfiguration.self,
            from: acknowledgedData
        )
        XCTAssertEqual(acknowledgedConfiguration, .defaultShortcut)
    }

    func testHelperLaunchesAndReopensMainWithoutCreatingAnotherInstance() throws {
        let productsDirectory = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let mainApplicationURL = productsDirectory.appendingPathComponent(
            "My Launchpad.app",
            isDirectory: true
        )
        let helperExecutable = productsDirectory
            .appendingPathComponent("My Launchpad Helper.app", isDirectory: true)
            .appendingPathComponent("Contents/MacOS/My Launchpad Helper", isDirectory: false)

        let existingBuiltApplications = runningBuiltMainApplications(at: mainApplicationURL)
        guard existingBuiltApplications.isEmpty else {
            throw XCTSkip("The built main application is already running")
        }

        defer {
            for application in runningBuiltMainApplications(at: mainApplicationURL) {
                application.terminate()
            }
        }

        try runHelperToggle(executableURL: helperExecutable)
        let launchedApplications = waitForBuiltMainApplications(
            at: mainApplicationURL,
            expectedCount: 1,
            timeout: 5
        )
        let launchedApplication = try XCTUnwrap(launchedApplications.first)
        XCTAssertEqual(launchedApplications.count, 1)

        XCTAssertEqual(kill(launchedApplication.processIdentifier, SIGKILL), 0)
        XCTAssertTrue(waitUntil(timeout: 5) {
            kill(launchedApplication.processIdentifier, 0) == -1 && errno == ESRCH
        })
        try runHelperToggle(executableURL: helperExecutable)
        let replacement = try XCTUnwrap(waitForBuiltMainApplications(
            at: mainApplicationURL, expectedCount: 1, timeout: 5
        ).first)
        XCTAssertNotEqual(replacement.processIdentifier, launchedApplication.processIdentifier)
        try runHelperToggle(executableURL: helperExecutable)
        XCTAssertTrue(
            waitUntil(timeout: 5) {
                self.runningBuiltMainApplications(at: mainApplicationURL).isEmpty
            }
        )
        XCTAssertTrue(launchedApplication.isTerminated)
    }

    func testExclusiveReplacementRetainsOldKeyOnConflictAndReleasesOnIncompatibleFile() throws {
        let scope = UUID()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(scope.uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(IntegrationContract.shortcutConfigurationFileName)
        let receiptURL = dir.appendingPathComponent(ShortcutRegistrationReceipt.filename)
        let helper = Process()
        helper.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("My Launchpad Helper.app/Contents/MacOS/My Launchpad Helper")
        var environment = ProcessInfo.processInfo.environment
        environment["MY_LAUNCHPAD_TEST_MODE"] = "1"
        environment["MY_LAUNCHPAD_TEMP_STORE"] = scope.uuidString
        helper.environment = environment

        func probe(_ key: UInt32, _ ref: inout EventHotKeyRef?) -> OSStatus {
            RegisterEventHotKey(key, UInt32(controlKey | optionKey | shiftKey | cmdKey),
                                EventHotKeyID(signature: 0x4D4C5453, id: key), GetApplicationEventTarget(),
                                UInt32(kEventHotKeyExclusive), &ref)
        }
        func request(_ code: UInt32) throws -> UUID {
            let request = ShortcutRegistrationRequest(configuration: .init(keyCode: code, modifiers: [.control, .option, .shift, .command]))
            try JSONEncoder().encode(request).write(to: url, options: .atomic)
            DistributedNotificationCenter.default().postNotificationName(IntegrationContract.shortcutConfigurationDidChange,
                                                                          object: nil, userInfo: nil, deliverImmediately: true)
            return try XCTUnwrap(request.requestID)
        }
        func outcome(_ id: UUID) throws -> Int32 {
            var receipt: ShortcutRegistrationReceipt?
            _ = waitUntil(timeout: 5) {
                guard let data = try? Data(contentsOf: receiptURL) else { return false }
                receipt = try? JSONDecoder().decode(ShortcutRegistrationReceipt.self, from: data)
                return receipt?.requestID == id
            }
            XCTAssertEqual(receipt?.requestID, id)
            return try XCTUnwrap(receipt?.status)
        }
        let first = UInt32(kVK_F17), second = UInt32(kVK_F18)
        var held: EventHotKeyRef?
        try XCTSkipUnless(probe(second, &held) == noErr, "Test key already in use")
        defer { if let held { UnregisterEventHotKey(held) } }
        let id = try request(first)
        try helper.run()
        defer { if helper.isRunning { helper.terminate(); helper.waitUntilExit() } }
        XCTAssertEqual(try outcome(id), noErr)
        XCTAssertEqual(try outcome(request(second)), OSStatus(eventHotKeyExistsErr))
        var ref: EventHotKeyRef?
        defer { if let ref { UnregisterEventHotKey(ref) } }
        XCTAssertEqual(probe(first, &ref), OSStatus(eventHotKeyExistsErr))
        UnregisterEventHotKey(try XCTUnwrap(held))
        held = nil
        XCTAssertEqual(try outcome(request(second)), noErr)
        XCTAssertEqual(probe(first, &ref), noErr)
        UnregisterEventHotKey(try XCTUnwrap(ref))
        ref = nil
        XCTAssertEqual(kill(helper.processIdentifier, SIGKILL), 0)
        helper.waitUntilExit()
        XCTAssertEqual(helper.terminationReason, .uncaughtSignal)
        XCTAssertEqual(probe(second, &ref), noErr)
        UnregisterEventHotKey(try XCTUnwrap(ref))
        ref = nil
        let restartRequest = try request(second)
        let restarted = Process()
        restarted.executableURL = helper.executableURL
        restarted.environment = environment
        try restarted.run()
        defer { if restarted.isRunning { restarted.terminate(); restarted.waitUntilExit() } }
        XCTAssertEqual(try outcome(restartRequest), noErr)
        XCTAssertEqual(probe(second, &ref), OSStatus(eventHotKeyExistsErr))
        let future = ShortcutConfiguration(protocolVersion: 999, keyCode: second, modifiers: [.option])
        try JSONEncoder().encode(future).write(to: url, options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(IntegrationContract.shortcutConfigurationDidChange,
                                                                      object: nil, userInfo: nil, deliverImmediately: true)
        XCTAssertTrue(waitUntil(timeout: 5) { probe(second, &ref) == noErr })
    }

    private func waitForFile(at url: URL, timeout: TimeInterval) -> Bool {
        waitUntil(timeout: timeout) {
            FileManager.default.fileExists(atPath: url.path)
        }
    }

    private func runHelperToggle(executableURL: URL) throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--toggle-launcher"]
        var environment = ProcessInfo.processInfo.environment
        environment["MY_LAUNCHPAD_TEST_MODE"] = "1"
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    private func runningBuiltMainApplications(at applicationURL: URL) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(
            withBundleIdentifier: "org.mylaunchpad.MyLaunchpad"
        ).filter {
            $0.bundleURL?.standardizedFileURL == applicationURL.standardizedFileURL
        }
    }

    private func waitForBuiltMainApplications(
        at applicationURL: URL,
        expectedCount: Int,
        timeout: TimeInterval
    ) -> [NSRunningApplication] {
        var applications: [NSRunningApplication] = []
        _ = waitUntil(timeout: timeout) {
            applications = self.runningBuiltMainApplications(at: applicationURL)
            return applications.count == expectedCount
        }
        return applications
    }

    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return condition()
    }
}

