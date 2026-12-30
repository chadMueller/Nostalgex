import Foundation

/// A library or server switch that no finished read has saved a guide for yet: the web tuner's
/// `nostalgex_library_choice_pending` (#406), the same rule.
///
/// The switch sets it. A read that finishes (not stopped) saves its own guide and clears it, also when a library is still
/// failing: a guide short of that library beats one that still holds what the viewer switched off. A read that is
/// stopped, fails or gets nothing leaves it, and it is tried again at most once an hour (`isOwed`), by a launch or the
/// 15-minute tick, until a read finishes. While the guide on screen is still the one from before the switch, nothing
/// else saves it (`AppState.guideHoldsOldLibraryChoice`), so a relaunch can never bring back what was switched off.
/// Kept in the app's defaults: two times, nothing else.
struct LibraryChoiceMark: Codable, Equatable {
    /// When the viewer made the switch (Unix seconds).
    var markedAt: Int
    /// When a read last set out with it (Unix seconds); nil until one has.
    var triedAt: Int?

    static let defaultsKey = "nostalgex_library_choice_pending"

    /// Owed a read: none has set out with it yet, or the last one did an hour ago or more.
    func isOwed(now: Int) -> Bool {
        guard let triedAt, now >= triedAt else { return true }
        return now - triedAt >= ScanGapLedger.rereadSeconds
    }

    static func load(_ defaults: UserDefaults = AppDefaults.standard) -> LibraryChoiceMark? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(LibraryChoiceMark.self, from: data)
    }

    static func save(_ mark: LibraryChoiceMark?, _ defaults: UserDefaults = AppDefaults.standard) {
        if let mark, let data = try? JSONEncoder().encode(mark) {
            defaults.set(data, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }
}
