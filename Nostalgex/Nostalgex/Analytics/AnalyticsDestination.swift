import Foundation

/// Whether this run of the app sends signals to TelemetryDeck at all (Chad, 2026-12-01: "shut off
/// the debug and ui tests - that seems silly to be tracking that"). The free plan counts every
/// signal, and simulator walks, UI tests, screenshot captures and Debug builds on the TVs were all
/// sending real ones. Only a Release build on a real Apple TV sends: App Store and TestFlight users.
enum AnalyticsDestination {
    /// Pure, so every case is tested without building a Release app.
    static func sendsSignals(isDebugBuild: Bool, isSimulator: Bool, isConfigured: Bool,
                             environment: [String: String], arguments: [String]) -> Bool {
        guard isConfigured, !isDebugBuild, !isSimulator else { return false }
        // Unit tests: the test host app is launched with this.
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        // UI tests and device harnesses: `isolatedApp` sets the harness root (HarnessIsolation),
        // and every `-uiTest...` flag is a test launch.
        if let root = environment["NOSTALGEX_HARNESS_ROOT"], !root.isEmpty { return false }
        if arguments.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
        // The on-device playback soak and timing probes.
        if environment["NOSTALGEX_PLAYBACK_SOAK"] != nil
            || arguments.contains(where: { $0 == "-playbackSoak" || $0.hasPrefix("playbackSoak=") }) { return false }
        return true
    }

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// This process.
    static var current: Bool {
        sendsSignals(isDebugBuild: isDebugBuild, isSimulator: isSimulator,
                     isConfigured: TelemetryDeckConfig.isConfigured,
                     environment: ProcessInfo.processInfo.environment,
                     arguments: ProcessInfo.processInfo.arguments)
    }
}
