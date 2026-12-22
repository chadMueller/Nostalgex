import Foundation

/// When the launch's background refresh of a stale library may start (`AppState.refreshLibraryOnceSettled`): once the
/// first channel has been playing for `afterPlaying`, or after `cap` whatever happens, so a channel that never starts
/// (a server that is down) never holds the refresh back for long.
enum LaunchRefreshDeferral {
    /// Two seconds of picture: the player is past its start and the guide has drawn.
    static let afterPlaying: TimeInterval = 2
    /// Fifteen seconds: longer than a first channel takes to start on an Apple TV HD.
    static let cap: TimeInterval = 15

    /// `waited`: seconds since the guide was handed over. `playingSince`: when, in those seconds, the first channel
    /// was first seen playing; nil while it has not.
    static func isSettled(waited: TimeInterval, playingSince: TimeInterval?,
                          afterPlaying: TimeInterval = afterPlaying, cap: TimeInterval = cap) -> Bool {
        if waited >= cap { return true }
        guard let playingSince else { return false }
        return waited - playingSince >= afterPlaying
    }
}
