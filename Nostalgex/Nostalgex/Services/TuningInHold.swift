import Foundation

/// How long the launch's TUNING IN card stays up at the least. On a fast Apple TV the saved guide is read and the grid
/// built in under a second, so the card would open from its line, flash, and be gone before it can be read: that looks
/// like a glitch. The launch holds it for the rest of `minimum` after it first showed, then hands over to the guide.
///
/// The hold only fills time the card has not already been up: a load that takes longer than `minimum` (any Apple TV HD,
/// and a 4K 1st gen most launches) adds nothing. It holds the launch's card only; the logo splash, TRY AGAIN and the
/// loads after a sign-in hand over as soon as the guide is built.
enum TuningInHold {
    /// Three seconds: the warm-up (0.32 s line, 0.6 s flash) is over by 1 s, which leaves about two seconds of the card
    /// at rest with the channel readable and the signal meter climbing a few times.
    static let minimum: TimeInterval = 3

    /// The time still to hold at `now` for a card that first showed at `shownAt`. Zero when no card showed, or it has
    /// been up for `minimum` already. Never more than `minimum`, even if the clock stepped back.
    static func remaining(shownAt: Date?, now: Date, minimum: TimeInterval = minimum) -> TimeInterval {
        guard let shownAt else { return 0 }
        return min(minimum, max(0, minimum - now.timeIntervalSince(shownAt)))
    }
}
