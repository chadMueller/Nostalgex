import Foundation

/// The "can't reach your server" screen: what happened, a few steps to check, and TRY AGAIN.
///
/// It replaces a single red line. Plex sign-in that found no server it could reach was the
/// most common way a first connect failed (`no_reachable_server`, Nov 23 to Dec 6 2026), and
/// the line told people to "enable Remote Access" without saying where, or what to check
/// first when the Apple TV and the server share a network.
///
/// The screen looks the same for every backend: title, one line about what happened,
/// numbered steps, one line on what to press, TRY AGAIN, BACK. Only the steps differ where
/// the fix differs: Plex is Remote Access and plex.direct, Jellyfin and Emby are the address,
/// the port and http or https. Kept out of SwiftUI so the copy can be tested.
struct ConnectHelp: Equatable {

    enum Problem: Equatable {
        /// Signed in to Plex; servers the viewer owns are on the account, none answered.
        case plexServerUnreachable(found: Int)
        /// Signed in to Plex; only servers shared by someone else, none answered.
        case plexSharedUnreachable(found: Int)
        /// Signed in to Plex; the account has no server at all.
        case plexNoServer
        /// Signed in to Plex, but the server list from plex.tv didn't come back.
        case plexTVUnreachable
        /// A Jellyfin or Emby address that didn't answer. `reason` is the specific line
        /// (`AppState.serverUnreachableMessage`), `address` what was tried.
        case serverUnreachable(MediaBackendKind, reason: String, address: String)
    }

    let problem: Problem
    let title: String
    let lead: String
    /// Shown small under the lead: the address that was tried (Jellyfin and Emby only).
    let address: String?
    let steps: [String]
    let footer: String

    init(_ problem: Problem) {
        self.problem = problem
        switch problem {
        case .plexServerUnreachable(let found):
            title = Copy.plexTitle
            lead = Copy.plexLead(found: found)
            address = nil
            steps = Copy.plexSteps
            footer = Copy.plexFooter
        case .plexSharedUnreachable(let found):
            title = Copy.sharedTitle
            lead = Copy.sharedLead(found: found)
            address = nil
            steps = Copy.sharedSteps
            footer = Copy.plexFooter
        case .plexNoServer:
            title = Copy.noServerTitle
            lead = Copy.noServerLead
            address = nil
            steps = Copy.noServerSteps
            footer = Copy.plexFooter
        case .plexTVUnreachable:
            title = Copy.plexTVTitle
            lead = Copy.plexTVLead
            address = nil
            steps = Copy.plexTVSteps
            footer = Copy.plexFooter
        case .serverUnreachable(let kind, let reason, let tried):
            title = Copy.serverTitle(kind)
            lead = reason
            address = tried
            steps = Copy.serverSteps(kind)
            footer = Copy.serverFooter
        }
    }

    /// Which Plex problem an empty discovery is. Only for a discovery that reached nothing.
    static func plexProblem(totalServers: Int, ownedServers: Int) -> Problem {
        if totalServers == 0 { return .plexNoServer }
        if ownedServers == 0 { return .plexSharedUnreachable(found: totalServers) }
        return .plexServerUnreachable(found: totalServers)
    }

    /// Every string the screen can show, for the copy tests.
    enum Copy {
        static let tryAgain = "TRY AGAIN"

        // Plex, servers the viewer owns.
        static let plexTitle = "CAN'T REACH YOUR PLEX SERVER"
        static func plexLead(found: Int) -> String {
            found == 1
                ? "You're signed in, and Plex found your server, but it didn't answer this Apple TV."
                : "You're signed in, and Plex found \(found) servers, but none answered this Apple TV."
        }
        static let plexSteps = [
            "Make sure Plex Media Server is running on your computer or NAS.",
            "Put this Apple TV on the same network as the server.",
            "Away from home? In Plex, open Settings, then Remote Access, and turn it on.",
            "Same network and still stuck? Your router may block plex.direct. In Plex, open Settings, then Network, and add the server's LAN address, like http://192.168.1.10:32400, to Custom server access URLs.",
        ]
        static let plexFooter = "Then press TRY AGAIN. You won't need a new code."

        // Plex, shared servers only: the fix is the owner's.
        static let sharedTitle = "CAN'T REACH THE SHARED PLEX SERVER"
        static func sharedLead(found: Int) -> String {
            found == 1
                ? "You're signed in, but the server shared with you didn't answer this Apple TV."
                : "You're signed in, but none of the \(found) servers shared with you answered this Apple TV."
        }
        static let sharedSteps = [
            "Ask the server's owner to check that Plex Media Server is running.",
            "Ask them to open Plex, then Settings, then Remote Access, and turn it on.",
            "Make sure this Apple TV is online.",
        ]

        // Plex, nothing on the account.
        static let noServerTitle = "NO PLEX SERVER ON THIS ACCOUNT"
        static let noServerLead = "You're signed in, but this Plex account has no Plex Media Server."
        static let noServerSteps = [
            "Nostalgex plays your own library, so it needs Plex Media Server running on a computer or NAS.",
            "Used a different account for your server? Press BACK and connect with that one.",
            "Just set one up? Make sure it's running and signed in to this Plex account.",
        ]

        // Plex, the server list didn't come back.
        static let plexTVTitle = "CAN'T REACH PLEX.TV"
        static let plexTVLead = "You're signed in, but the list of your servers didn't come back from plex.tv."
        static let plexTVSteps = [
            "Make sure this Apple TV is online. Its Settings, then Network, shows the connection.",
            "plex.tv may be busy. Give it a minute.",
        ]

        // Jellyfin and Emby: the address.
        static func serverTitle(_ kind: MediaBackendKind) -> String { "CAN'T REACH YOUR \(kind.displayName.uppercased()) SERVER" }
        static func serverSteps(_ kind: MediaBackendKind) -> [String] {
            let name = kind.displayName
            return [
                "Make sure \(name) is running on your computer or NAS.",
                "Check the address and port. \(name) uses port 8096 unless you changed it.",
                "Use http:// unless you set up HTTPS on the server. HTTPS is usually port 8920.",
                "Put this Apple TV on the same network as the server, or use an address that works from outside it.",
            ]
        }
        static let serverFooter = "Then press TRY AGAIN, or BACK to change the address."

        static var all: [String] {
            var lines: [String] = [tryAgain, plexTitle, plexLead(found: 1), plexLead(found: 2), plexFooter]
            lines += [sharedTitle, sharedLead(found: 1), sharedLead(found: 3)]
            lines += [noServerTitle, noServerLead, plexTVTitle, plexTVLead, serverFooter]
            lines += plexSteps
            lines += sharedSteps
            lines += noServerSteps
            lines += plexTVSteps
            for kind in [MediaBackendKind.jellyfin, .emby] {
                lines.append(serverTitle(kind))
                lines += serverSteps(kind)
            }
            return lines
        }
    }
}
