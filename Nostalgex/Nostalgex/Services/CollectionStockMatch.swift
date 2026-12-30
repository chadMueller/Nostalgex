import Foundation

/// The "Exists: CH N NAME" warning on a server collection: a stock channel whose name the
/// collection's title matches. Fuzzy on purpose: "collection" is dropped, "80's" reads as
/// "80s", either name may hold the other, and a decade in the title matches a channel with
/// that decade in its name. The web tuner's `matchStaticChannel`, Roku's
/// `NxCollectionsMatchStatic` and Android's `Collections.matchStaticChannel` answer the same.
enum CollectionStockMatch {
    /// A stock channel as the scan compares it: its lower-cased name and the label shown.
    struct Entry {
        let name: String
        let label: String
    }

    static func entries(for channels: [Channel]) -> [Entry] {
        channels.map { Entry(name: $0.name.lowercased(), label: "CH \($0.number) \($0.name)") }
    }

    /// True when every member is a music video. The stock channels are films and shows, so a
    /// set of music videos called "80's" is not a copy of 80S SITCOMS.
    static func isMusicVideoSet(_ items: [PlexMediaItem]) -> Bool {
        !items.isEmpty && items.allSatisfy { ($0.librarySource ?? .movie) == .musicVideo }
    }

    /// The label of the first stock channel the title matches, or nil. Never one for a set of
    /// music videos.
    static func label(title: String, items: [PlexMediaItem], in lookup: [Entry]) -> String? {
        if isMusicVideoSet(items) { return nil }
        let collectionClean = title.lowercased()
            .replacingOccurrences(of: " collection", with: "")
            .replacingOccurrences(of: "collection", with: "")
            .replacingOccurrences(of: "'s", with: "s")
            .replacingOccurrences(of: "\u{2019}s", with: "s") // curly apostrophe
            .trimmingCharacters(in: .whitespaces)

        // Decade from the name ("2000s" -> "00s", "1980s" -> "80s").
        let decadeNormalized: String? = {
            let digits = collectionClean.filter { $0.isNumber }
            if digits.count == 4, let year = Int(digits) {
                return String(format: "%02ds", year % 100)
            } else if digits.count == 2 {
                return "\(digits)s"
            }
            return nil
        }()

        return lookup.first { entry in
            if entry.name.contains(collectionClean) || collectionClean.contains(entry.name) {
                return true
            }
            if let decade = decadeNormalized, entry.name.contains(decade) {
                return true
            }
            return false
        }?.label
    }
}
