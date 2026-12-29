import CryptoKit
import Foundation

// MARK: - On-disk daily EPG manifest (one calendar day per channel)

struct StoredManifestBlock: Codable, Equatable {
    let ratingKey: String
    let startUnix: Int
    let endUnix: Int
}

struct DailyManifestFile: Codable {
    var schemaVersion: Int
    let channelId: Int
    let dayKey: String
    let credentialFingerprint: String
    let poolFingerprint: String
    let blocks: [StoredManifestBlock]
}

enum DailyManifestStore {
    /// 2: the lineup's days are packed together, so one title is never on two channels at once
    /// (DailyManifestScheduler.packLineupDay). A day stored at 1 is packed again once, from
    /// what aired the day before, which still reads at any version.
    /// 3: a programme's slot is its real runtime in seconds, the day starts when the programme running over midnight
    /// from yesterday ends, and the filler loop no longer cuts or shortens a block at midnight (#315). A day stored at
    /// 2 has minute slots and is packed again once.
    /// 4: CLASSIC RERUNS airs two consecutive episodes of a show, not any two (EPISODE ORDER, I-103). A day stored at
    /// 3 is packed again once.
    /// 6: FILM ROTATION and the SAME-DAY RULE (I-158). The web engine's number: its 5 was this app's 4, and 5 is skipped
    /// here so both say 6. A day stored at 4 is packed again once.
    static let schemaVersion = 6
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private static let decoder = JSONDecoder()

    /// The pool a day was packed from: each item's key and its slot in seconds. The slot is in it because a stored day
    /// carries the lengths it was packed with (#315): the first guide of a Jellyfin or Emby TV comes up from a snapshot
    /// read before runtimes were kept, packs minute slots and saves them, and the rescan that follows adds the
    /// runtimes to the same keys. Without the slot in the fingerprint that day would stay at minute slots, and a file
    /// would run past its slot until midnight.
    ///
    /// Remembered for the pool it was worked out for (`FingerprintMemo`): the guide asks for every channel's today and
    /// tomorrow on each build, and the hand-off, the guide's own first build and every later rebuild ask again for the
    /// same pools. Working it out is a sort and a SHA-256 over the whole pool, about 0.46 ms a pool on the simulator
    /// and 41 ms of a 46-channel guide build; a remembered one costs a hash of the ids and slots.
    static func poolFingerprint(items: [PlexMediaItem], rules: FilmScheduling.Rules = .current) -> String {
        // EPISODE ORDER (I-103) is part of it: a day packed under another order is packed again. CLASSIC RERUNS
        // adds nothing, so every day stored before the setting existed still matches.
        // FILM ROTATION and the SAME-DAY RULE (I-158) too: a switch that is off adds to it; both on add nothing.
        let suffix = EpisodeOrder.current.fingerprintSuffix + rules.fingerprintSuffix
        let key = FingerprintMemo.Key(items: items, suffix: suffix)
        if let hit = FingerprintMemo.shared.value(for: key) { return hit }
        let value = uncachedPoolFingerprint(items: items, suffix: suffix)
        FingerprintMemo.shared.store(value, for: key)
        return value
    }

    /// The fingerprint worked out from scratch. `poolFingerprint` is the one to call; tests compare the two.
    static func uncachedPoolFingerprint(items: [PlexMediaItem], suffix: String = EpisodeOrder.current.fingerprintSuffix + FilmScheduling.fingerprintSuffix) -> String {
        let sorted = items.map { "\($0.id)@\($0.slotSeconds)" }.sorted().joined(separator: ",") + suffix
        let digest = SHA256.hash(data: Data(sorted.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Pool fingerprints already worked out in this run of the app. The key is every item's id and slot in the pool's
    /// order, with the count and the EPISODE ORDER suffix, so any change to the pool (an item in or out, a runtime, the
    /// setting) is a different key and is worked out again; the same pool in another order is a miss, never a wrong
    /// answer. In memory only, emptied when it reaches `limit`.
    final class FingerprintMemo: @unchecked Sendable {
        static let shared = FingerprintMemo()
        static let limit = 2048

        struct Key: Hashable {
            let count: Int
            let firstID: String
            let lastID: String
            let suffix: String
            let digest: Int

            init(items: [PlexMediaItem], suffix: String) {
                var hasher = Hasher()
                for item in items {
                    hasher.combine(item.id)
                    hasher.combine(item.slotSeconds)
                }
                count = items.count
                firstID = items.first?.id ?? ""
                lastID = items.last?.id ?? ""
                self.suffix = suffix
                digest = hasher.finalize()
            }
        }

        private let lock = NSLock()
        private var values: [Key: String] = [:]
        private var hits = 0

        /// Answers given from memory since the last `removeAll`. Tests read it.
        var hitCount: Int {
            lock.lock(); defer { lock.unlock() }
            return hits
        }

        func value(for key: Key) -> String? {
            lock.lock(); defer { lock.unlock() }
            guard let value = values[key] else { return nil }
            hits += 1
            return value
        }

        func store(_ value: String, for key: Key) {
            lock.lock(); defer { lock.unlock() }
            if values.count >= Self.limit { values.removeAll(keepingCapacity: true) }
            values[key] = value
        }

        func removeAll() {
            lock.lock(); defer { lock.unlock() }
            values.removeAll()
            hits = 0
        }
    }

    static func localDayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return "1970-01-01" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func startOfLocalDay(for date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// The start of the local day after the one containing `date`.
    ///
    /// Where the clocks change a day is 23 or 25 hours long (23.5 or 24.5 on Lord Howe), so
    /// midnight plus 86,400 s lands an hour short of the next midnight when they go back and an
    /// hour into the next day when they go forward. 36 hours after a day's start is always inside
    /// the next day, and that day's start is the answer, even where midnight itself is skipped
    /// (Santiago, Havana, Beirut). Stepping `.day` from a start that fell at 1 AM would keep the
    /// 1 AM. Mirrors `startOfNextLocalDayMs` in scripts/nostalgex-daily-manifest.js.
    static func startOfNextLocalDay(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: startOfLocalDay(for: date, calendar: calendar).addingTimeInterval(36 * 3600))
    }

    /// The key of the local day before the one containing `date`. 12 hours before a day's start
    /// is always inside the day before; 24 hours before the day after the clocks go forward is
    /// two days back. Mirrors `previousLocalDayKey` in scripts/nostalgex-daily-manifest.js.
    static func previousLocalDayKey(before date: Date, calendar: Calendar = .current) -> String {
        localDayKey(for: startOfLocalDay(for: date, calendar: calendar).addingTimeInterval(-12 * 3600),
                    calendar: calendar)
    }

    static func localDayNumber(for date: Date, calendar: Calendar = .current) -> Int {
        Int(startOfLocalDay(for: date, calendar: calendar).timeIntervalSince1970 / 86400)
    }

    /// FILM ROTATION (I-158): the days since 1970-01-01 of the local calendar date of `date` (year, month and day read in
    /// the calendar's zone, then counted as if UTC), so every date is its own number, also where the clocks change.
    /// `localDayNumber` floors the UTC instant of local midnight, which gives London's 2027-03-28 and 29 one number; the
    /// daily shuffle's seeds keep using it as they were. Mirrors `rotationDayNumber` in scripts/nostalgex-daily-manifest.js.
    /// Always the Gregorian calendar in `calendar`'s zone: a device set to the Buddhist or Japanese calendar reads other
    /// years.
    static func rotationDayNumber(for date: Date, calendar: Calendar = .current) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return daysFromCivil(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date, whole numbers only (H. Hinnant's days_from_civil).
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    private static func baseDirectory(credentialFingerprint: String) -> URL? {
        guard let root = LocalStore.rootDirectory else { return nil }
        let dir = root
            .appendingPathComponent("daily_manifests", isDirectory: true)
            .appendingPathComponent(credentialFingerprint, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return dir
    }

    private static func fileURL(channelId: Int, dayKey: String, credentialFingerprint: String) -> URL? {
        baseDirectory(credentialFingerprint: credentialFingerprint)?
            .appendingPathComponent("\(channelId)_\(dayKey).json")
    }

    static func load(
        channelId: Int,
        dayKey: String,
        credentialFingerprint: String,
        expectedPoolFingerprint: String
    ) -> DailyManifestFile? {
        guard let url = fileURL(channelId: channelId, dayKey: dayKey, credentialFingerprint: credentialFingerprint),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let manifest = try decoder.decode(DailyManifestFile.self, from: data)
            guard manifest.schemaVersion == schemaVersion,
                  manifest.credentialFingerprint == credentialFingerprint,
                  manifest.poolFingerprint == expectedPoolFingerprint else {
                return nil
            }
            return manifest
        } catch {
            print("[Plex90] Manifest: load failed CH\(channelId) \(dayKey): \(error)")
            return nil
        }
    }

    static func save(_ manifest: DailyManifestFile) {
        guard let url = fileURL(
            channelId: manifest.channelId,
            dayKey: manifest.dayKey,
            credentialFingerprint: manifest.credentialFingerprint
        ) else { return }
        do {
            let data = try encoder.encode(manifest)
            try data.write(to: url, options: .atomic)
        } catch {
            print("[Plex90] Manifest: save failed CH\(manifest.channelId) \(manifest.dayKey): \(error)")
        }
    }

    /// A stored day's blocks, in the order they air, whatever schema or pool stored them; []
    /// if the day was never scheduled. What aired yesterday, and what ran past its midnight.
    static func storedBlocks(channelId: Int, dayKey: String, credentialFingerprint: String) -> [StoredManifestBlock] {
        guard let url = fileURL(channelId: channelId, dayKey: dayKey, credentialFingerprint: credentialFingerprint),
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let manifest = try? decoder.decode(DailyManifestFile.self, from: data) else {
            return []
        }
        return manifest.blocks
    }

    static func airedRatingKeys(channelId: Int, dayKey: String, credentialFingerprint: String) -> Set<String> {
        guard let dir = baseDirectory(credentialFingerprint: credentialFingerprint) else { return [] }
        let url = dir.appendingPathComponent("\(channelId)_\(dayKey).json")
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let manifest = try? decoder.decode(DailyManifestFile.self, from: data) else {
            return []
        }
        return Set(manifest.blocks.map(\.ratingKey))
    }

    /// The item a channel was airing right before midnight, if that day was ever scheduled.
    /// `blocks` is written in chronological order (packDay appends as it packs the day), so
    /// the last element is the last thing that aired. Used to stop a title from playing
    /// again immediately after midnight -- the same seam-duplicate the wraparound fill
    /// guards against within a day, one level up at the day boundary.
    static func lastAiredRatingKey(channelId: Int, dayKey: String, credentialFingerprint: String) -> String? {
        guard let dir = baseDirectory(credentialFingerprint: credentialFingerprint) else { return nil }
        let url = dir.appendingPathComponent("\(channelId)_\(dayKey).json")
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let manifest = try? decoder.decode(DailyManifestFile.self, from: data) else {
            return nil
        }
        return manifest.blocks.last?.ratingKey
    }

    /// Copies the stored days `dayKeys` from one fingerprint's folder to another's, replacing
    /// what the target held for them. For ScheduleTiming, which packs in a scratch folder so a
    /// TV's own schedules are never touched.
    static func copyDays(_ dayKeys: [String], from source: String, to target: String) {
        guard let src = baseDirectory(credentialFingerprint: source),
              let dst = baseDirectory(credentialFingerprint: target),
              let names = try? FileManager.default.contentsOfDirectory(atPath: src.path) else { return }
        for name in names where dayKeys.contains(where: { name.hasSuffix("_\($0).json") }) {
            let to = dst.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: to)
            try? FileManager.default.copyItem(at: src.appendingPathComponent(name), to: to)
        }
    }

    static func clearAll(credentialFingerprint: String? = nil) {
        guard let root = LocalStore.rootDirectory else { return }
        let manifests = root.appendingPathComponent("daily_manifests", isDirectory: true)
        if let fp = credentialFingerprint {
            try? FileManager.default.removeItem(at: manifests.appendingPathComponent(fp, isDirectory: true))
        } else {
            try? FileManager.default.removeItem(at: manifests)
        }
        DailyManifestScheduler.invalidateMemo()
    }

    /// What a library refresh purges: every day except today and yesterday (see `purgeDays`).
    static func purgeStaleDays(now: Date = Date(), credentialFingerprint: String, calendar: Calendar = .current) {
        purgeDays(keeping: localDayKey(for: now, calendar: calendar),
                  alsoKeeping: [previousLocalDayKey(before: now, calendar: calendar)],
                  credentialFingerprint: credentialFingerprint)
    }

    /// Delete manifest files for any day key other than `keepDayKey`.
    /// Preserves today's schedule so a library refresh (background or foreground)
    /// can't blow away an EPG the user is currently watching.
    ///
    /// Also drops the scheduler's in-memory memo: this runs right after a library
    /// rebuild, and a refreshed pool can keep the same shape (and therefore the same
    /// memo key) while its contents differ.
    ///
    /// `alsoKeeping` are more day keys to leave alone. Yesterday's is one: a programme that runs over midnight is
    /// on air from yesterday's file until it ends, in the guide and in what Now Playing and Up Next read (#315), so
    /// a refresh just after midnight that deleted it blanked both. `purgeStaleDays` is the call that keeps it.
    static func purgeDays(keeping keepDayKey: String, alsoKeeping extraDayKeys: [String] = [], credentialFingerprint: String) {
        DailyManifestScheduler.invalidateMemo()
        guard let dir = baseDirectory(credentialFingerprint: credentialFingerprint) else { return }
        let suffixes = ([keepDayKey] + extraDayKeys).map { "_\($0).json" }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var removed = 0
        for url in entries where url.pathExtension == "json" && !suffixes.contains(where: { url.lastPathComponent.hasSuffix($0) }) {
            do {
                try fm.removeItem(at: url)
                removed += 1
            } catch {
                print("[Plex90] Manifest: purge failed for \(url.lastPathComponent): \(error)")
            }
        }
        if removed > 0 {
            print("[Plex90] Manifest: purged \(removed) stale day file(s), kept \(keepDayKey)")
        }
    }
}
