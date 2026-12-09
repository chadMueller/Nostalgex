import Foundation

/// Live franchises (2026-12-08): the franchise dictionary is built from the franchises.json on nostalgex.app when a
/// good copy has been fetched, so a new franchise or a fixed title list reaches Apple TVs without an App Store build.
/// The same pattern as `ChannelConfigStore` for channels.json, file for file:
///
/// - Checked at launch, on return to the foreground and from the 15 minute loop, never more than once in
///   `ChannelConfigStore.checkInterval`; conditional (ETag), so an unchanged file is a 304.
/// - Kept only when it passes `verdict`: it decodes with the same `FranchiseDictionary.decode` as the bundled file,
///   it has at least one franchise, its optional `formatVersion` is at most 1 (missing counts as 1), and its content
///   `version` is not older than the copy this build carries. A bad download never replaces the kept copy, so a
///   missing, empty or broken file can never empty the franchises.
/// - Built from: the kept copy if it still passes, else the bundled one.
/// - Applied only where the guide is rebuilt anyway (`loadLibrary` at launch, or the live-rules safe point in
///   `AppState+LiveChannels`), so a new copy never lands mid-programme.
///
/// Channel numbers: a new franchise ships with `defaultOn: false`, so it takes no number until a viewer switches it
/// on. An entry that takes over a collection the app found on its own keeps that one's switch
/// (`FranchiseDictionary.inheritedIDs`) and its name, so its number does not move.
enum FranchiseConfigStore {
    static let liveURL = URL(string: "https://www.nostalgex.app/franchises.json")!
    /// The newest franchises.json format this build reads.
    static let maxFormatVersion = FranchiseDictionary.supportedFormatVersion
    static let timeout: TimeInterval = ChannelConfigStore.timeout
    static let blockingTimeout: TimeInterval = ChannelConfigStore.blockingTimeout
    static let lastFetchKey = "nostalgex_live_franchises_fetched_at"
    static let etagKey = "nostalgex_live_franchises_etag"
    static let appliedVersionKey = "nostalgex_franchises_applied_version"

    static var cacheURL: URL? { LocalStore.rootDirectory?.appendingPathComponent("franchises-live.json") }

    enum Verdict: Equatable {
        case accepted(version: Int)
        case invalid
        case noFranchises
        case olderThanBundled(live: Int, bundled: Int)
        case unsupportedFormat(Int)
    }

    private struct Header: Decodable {
        let version: Int?
        let formatVersion: Int?
    }

    /// Whether a downloaded or kept franchises.json may be built from.
    static func verdict(for data: Data, bundledVersion: Int) -> Verdict {
        guard let header = try? JSONDecoder().decode(Header.self, from: data), let version = header.version else { return .invalid }
        let format = header.formatVersion ?? 1
        guard format <= maxFormatVersion else { return .unsupportedFormat(format) }
        guard let definitions = try? FranchiseDictionary.decode(data) else { return .invalid }
        guard !definitions.isEmpty else { return .noFranchises }
        guard version >= bundledVersion else { return .olderThanBundled(live: version, bundled: bundledVersion) }
        return .accepted(version: version)
    }

    static func bundledData() -> Data? {
        guard let url = Bundle.main.url(forResource: "franchises", withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }

    static func version(of data: Data?) -> Int {
        guard let data, let h = try? JSONDecoder().decode(Header.self, from: data) else { return 0 }
        return h.version ?? 0
    }

    struct Active {
        let definitions: [FranchiseDefinition]
        let version: Int
        /// "live", "bundled" or "none", for the log.
        let source: String
    }

    /// The dictionary the franchises are built from: the kept live copy when it still passes, else the bundled one.
    static func active(bundled: Data? = bundledData(), cached: Data? = cacheURL.flatMap { try? Data(contentsOf: $0) }) -> Active {
        let bundledVersion = version(of: bundled)
        if let cached, case .accepted(let v) = verdict(for: cached, bundledVersion: bundledVersion),
           let defs = try? FranchiseDictionary.decode(cached) {
            return Active(definitions: defs, version: v, source: "live")
        }
        if let bundled, let defs = try? FranchiseDictionary.decode(bundled) {
            return Active(definitions: defs, version: bundledVersion, source: "bundled")
        }
        return Active(definitions: FranchiseDictionary.bundled, version: 0, source: "none")
    }

    /// Puts `active` in place for every franchise lookup and records it as the one the next build uses.
    @discardableResult
    static func installActive(_ active: Active = active(), defaults: UserDefaults = AppDefaults.standard) -> Active {
        FranchiseDictionary.install(active.definitions)
        recordApplied(version: active.version, defaults: defaults)
        return active
    }

    /// The kept copy is missing, or the last check was `ChannelConfigStore.checkInterval` ago or more.
    static func isDue(now: Date = Date(), defaults: UserDefaults = AppDefaults.standard) -> Bool {
        let cachedExists = cacheURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        return ChannelConfigStore.isCheckDue(lastCheck: defaults.double(forKey: lastFetchKey), keptCopyExists: cachedExists, now: now)
    }

    /// The version the franchises in memory were last built from; the bundled copy's on an install that predates this.
    static func appliedVersion(defaults: UserDefaults = AppDefaults.standard, bundledVersion: Int) -> Int {
        let v = defaults.integer(forKey: appliedVersionKey)
        return v > 0 ? v : bundledVersion
    }

    static func recordApplied(version: Int, defaults: UserDefaults = AppDefaults.standard) {
        defaults.set(version, forKey: appliedVersionKey)
    }

    private static let inFlight = NSLock()
    nonisolated(unsafe) private static var checking = false

    /// What a finished download does to the kept copy: a passing file replaces it, anything else leaves it.
    @discardableResult
    static func store(downloaded data: Data, bundledVersion: Int, to url: URL?) -> Verdict {
        let v = verdict(for: data, bundledVersion: bundledVersion)
        if case .accepted = v, let url {
            try? data.write(to: url, options: .atomic)
        }
        return v
    }

    static func request(etag: String?, timeout: TimeInterval) -> URLRequest {
        var req = URLRequest(url: liveURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag, !etag.isEmpty { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return req
    }

    /// Asks nostalgex.app for franchises.json and keeps it when it passes. Never throws, never waits longer than
    /// `timeout`. XCTest runs never reach the network.
    static func refresh(session: URLSession = .shared, timeout: TimeInterval = FranchiseConfigStore.timeout) async {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        inFlight.lock()
        if checking { inFlight.unlock(); return }
        checking = true
        inFlight.unlock()
        defer { inFlight.lock(); checking = false; inFlight.unlock() }
        let keptCopyExists = cacheURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let etag = keptCopyExists ? AppDefaults.standard.string(forKey: etagKey) : nil
        do {
            let (data, response) = try await session.data(for: request(etag: etag, timeout: timeout))
            let http = response as? HTTPURLResponse
            AppDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastFetchKey)
            if http?.statusCode == 304 {
                print("[Plex90] CONFIG: live franchises.json unchanged (304)")
                return
            }
            guard http?.statusCode == 200 else {
                print("[Plex90] CONFIG: live franchises.json answered \(http?.statusCode ?? 0), keeping what we have")
                return
            }
            let v = store(downloaded: data, bundledVersion: version(of: bundledData()), to: cacheURL)
            if case .accepted = v {
                AppDefaults.standard.set(http?.value(forHTTPHeaderField: "ETag"), forKey: etagKey)
            }
            print("[Plex90] CONFIG: live franchises.json \(v)")
        } catch {
            AppDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastFetchKey)
            print("[Plex90] CONFIG: live franchises.json failed: \(error.localizedDescription), keeping what we have")
        }
    }
}
