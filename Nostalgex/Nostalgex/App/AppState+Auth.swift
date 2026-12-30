import Foundation
import Observation
import SwiftUI
import AVFoundation
import Combine
import UIKit
import os

// Authentication, credential persistence, server session lifecycle and 401 handling.
// Split out of AppState.swift; behavior unchanged.
extension AppState {
    // MARK: - Credentials (Keychain)

    /// Loads credentials from Keychain only when we don't already have them in memory.
    /// This avoids clobbering a just-acquired token/serverURL during the PIN auth flow.
    func hydrateCredentialsIfNeeded() {
        if TestLaunchFlags.isOn("-uiTestResetCredentials") || TestLaunchFlags.isOn("-reproAppReviewFlow") {
            return
        }
        // Restore the last-load timestamp from UserDefaults so the "loaded < 24h
        // ago" gate works even before any snapshot restore attempt.
        if lastLoadAtUnix == 0 {
            let saved = AppDefaults.standard.integer(forKey: Self.lastLoadKey)
            if saved > 0 { lastLoadAtUnix = saved }
        }
        guard !hasCredentials else { return }
        loadCredentials()
    }

    func loadCredentials() {
        // Migrate from UserDefaults to Keychain (one-time)
        if let legacyURL = AppDefaults.standard.string(forKey: "plex_server_url"), !legacyURL.isEmpty {
            credentialStore.save(key: "plex_server_url", value: Self.normalizePlexServerURL(legacyURL))
            AppDefaults.standard.removeObject(forKey: "plex_server_url")
        }
        if let legacyToken = AppDefaults.standard.string(forKey: "plex_token"), !legacyToken.isEmpty {
            credentialStore.save(key: "plex_token", value: legacyToken)
            AppDefaults.standard.removeObject(forKey: "plex_token")
        }

        serverURL = Self.normalizePlexServerURL(credentialStore.load(key: "plex_server_url") ?? "")
        token = credentialStore.load(key: "plex_token") ?? ""

        // Backend selection (defaults to Plex for existing installs).
        backendKind = credentialStore.load(key: Self.backendKindKey)
            .flatMap(MediaBackendKind.init(rawValue:)) ?? .plex
        jellyfinUserId = credentialStore.load(key: Self.jellyfinUserIdKey) ?? ""

        // One-time migration: re-save credentials under AfterFirstUnlock (was ThisDeviceOnly,
        // which doesn't survive device restores or tvOS updates). Harmless if already migrated.
        let keychainMigrationKey = "plex90_keychain_v2_migrated"
        if !token.isEmpty && !AppDefaults.standard.bool(forKey: keychainMigrationKey) {
            credentialStore.save(key: "plex_token", value: token)
            if !serverURL.isEmpty { credentialStore.save(key: "plex_server_url", value: serverURL) }
            AppDefaults.standard.set(true, forKey: keychainMigrationKey)
        }

        // Load the multi-server selection. Migrate a legacy single server into the list.
        if let json = credentialStore.load(key: Self.serversKey),
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([ServerRef].self, from: data),
           !decoded.isEmpty {
            let cleaned = Self.dedupingServers(decoded)
            selectedServers = cleaned
            if cleaned.count != decoded.count {
                print("[Plex90] AUTH: server list had \(decoded.count - cleaned.count) duplicate entr\(decoded.count - cleaned.count == 1 ? "y" : "ies") for the same server, removed")
                persistSelectedServers()
            }
        } else if !serverURL.isEmpty {
            selectedServers = [ServerRef(
                machineIdentifier: serverURL,
                name: serverName.isEmpty ? "Plex Server" : serverName,
                baseURL: serverURL,
                owned: true,
                token: token
            )]
            persistSelectedServers()
        }
        syncPrimaryServerFields()
    }

    /// Pure so the marker/status matrix is unit-testable without a keychain.
    static func signInLossDiagnosis(markerPresent: Bool, statuses: [String: Int]) -> String? {
        guard markerPresent else { return nil }
        let token = statuses["plex_token"].map(String.init) ?? "?"
        return "THIS DEVICE LOST YOUR SAVED SIGN-IN (CODE \(token)). PLEASE REPORT THAT CODE."
    }

    /// Launch-time hydration with a short retry for transient keychain refusals, and a
    /// diagnosis when the sign-in is genuinely gone.
    func hydrateCredentialsWithRetry() async {
        defer { didAttemptCredentialHydration = true }
        for attempt in 0 ..< 3 {
            hydrateCredentialsIfNeeded()
            if hasCredentials {
                // Sign-ins that predate the marker never got one at sign-in time, so a
                // later loss on those devices was silent. Any successful launch load is
                // proof this device held a sign-in.
                AppDefaults.standard.set(true, forKey: Self.hasHeldSignInMarkerKey)
                return
            }
            let statuses = KeychainService.lastLoadStatuses()
            let transient = statuses.values.contains { KeychainService.isTransientLoadStatus($0) }
            guard transient, attempt < 2 else { break }
            print("[Plex90] AUTH: keychain not ready \(statuses), retrying load \(attempt + 1)")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        if !hasCredentials {
            signInLossDiagnostic = Self.signInLossDiagnosis(
                markerPresent: AppDefaults.standard.bool(forKey: Self.hasHeldSignInMarkerKey),
                statuses: KeychainService.lastLoadStatuses()
            )
            if let diagnostic = signInLossDiagnostic {
                print("[Plex90] AUTH: \(diagnostic)")
                // Fire once per launch — hydrateCredentialsWithRetry is a launch path.
                // Report the primary token's OSStatus (short digits, not PII).
                let keychainStatus = KeychainService.lastLoadStatuses()["plex_token"].map(String.init) ?? "?"
                Analytics.track(.credentialsSignInLost(code: keychainStatus))
            }
        }
    }

    func saveCredentials() {
        serverURL = Self.normalizePlexServerURL(serverURL)
        // Every write is verified by reading it back, so a false here means this sign-in will
        // not survive relaunch. Recorded rather than ignored: silently losing the session is
        // the single most trust-damaging failure this app has, and the user deserves to know
        // it happened rather than blaming themselves for "getting logged out again".
        var allPersisted = true
        allPersisted = credentialStore.save(key: "plex_server_url", value: serverURL) && allPersisted
        allPersisted = credentialStore.save(key: "plex_token", value: token) && allPersisted
        allPersisted = credentialStore.save(key: Self.backendKindKey, value: backendKind.rawValue) && allPersisted
        allPersisted = credentialStore.save(key: Self.jellyfinUserIdKey, value: jellyfinUserId) && allPersisted
        credentialsArePersistent = allPersisted
        InstallDiagnostics.log.notice("save: persisted=\(allPersisted) \(InstallDiagnostics.summary(), privacy: .public)")
        signInLossDiagnostic = nil
        lastSignOutNotice = nil
        AppDefaults.standard.removeObject(forKey: Self.lastSignOutNoticeKey)
        AppDefaults.standard.set(true, forKey: Self.hasHeldSignInMarkerKey)
        if !allPersisted {
            print("[Plex90] AUTH: credentials could not be persisted — sign-in will be lost on relaunch")
            Analytics.track(.credentialsPersistFailed)
        }
        persistSelectedServers()
    }

    /// Replaces the selected-server list, keeps the primary display fields in sync, and persists.
    func setSelectedServers(_ servers: [ServerRef]) {
        let previous = selectedServers
        selectedServers = Self.dedupingServers(servers)
        // Moving to a server none of the old ones is: the last playback failure Settings
        // shows was about a library the viewer has left. Adding or removing one server of
        // several keeps it.
        if !previous.isEmpty, !Self.sharesAServer(previous, selectedServers) {
            PlaybackDiagnostics.clear()
        }
        syncPrimaryServerFields()
        persistSelectedServers()
        // A different server set is a different library; nothing a running scan brings
        // back belongs in it.
        invalidateInFlightLibraryLoads()
    }

    /// Whether two server lists have a server in common: the same identifier, or the same
    /// host and port (a pre-multi-server install keyed its one server by URL).
    static func sharesAServer(_ a: [ServerRef], _ b: [ServerRef]) -> Bool {
        let ids = Set(b.map(\.machineIdentifier))
        let hosts = Set(b.map { serverHostKey($0.baseURL) })
        return a.contains { ids.contains($0.machineIdentifier) || hosts.contains(serverHostKey($0.baseURL)) }
    }

    /// One entry per physical server. A pre-multi-server install migrated its single server
    /// as a ServerRef keyed by its URL; discovery later added the same server keyed by its
    /// machine identifier, and toggling in Settings compared identifiers, so both survived.
    /// The library was then scanned once per entry and every pool held every title twice,
    /// which is what aired the same film back to back and trapped on duplicate keys.
    /// Same host and port means the same server; the entry with a real identifier wins.
    static func dedupingServers(_ servers: [ServerRef]) -> [ServerRef] {
        func host(_ url: String) -> String {
            guard let u = URL(string: url), let h = u.host?.lowercased() else { return url.lowercased() }
            return "\(h):\(u.port ?? 32400)"
        }
        func isLegacy(_ s: ServerRef) -> Bool { s.machineIdentifier.lowercased().hasPrefix("http") }
        var out: [ServerRef] = []
        for s in servers {
            if let i = out.firstIndex(where: { $0.machineIdentifier == s.machineIdentifier || host($0.baseURL) == host(s.baseURL) }) {
                if isLegacy(out[i]) && !isLegacy(s) { out[i] = s }
                continue
            }
            out.append(s)
        }
        return out
    }

    private func persistSelectedServers() {
        guard let data = try? JSONEncoder().encode(selectedServers),
              let json = String(data: data, encoding: .utf8) else { return }
        credentialStore.save(key: Self.serversKey, value: json)
    }

    /// Mirrors the primary (first) server into `serverURL`/`serverName` for display
    /// and the single-server fallback paths.
    private func syncPrimaryServerFields() {
        if let primary = selectedServers.first {
            serverURL = primary.baseURL
            serverName = primary.name
        }
    }

    /// Login picker confirmed: lock in the chosen servers, then let library selection
    /// decide whether to show its own screen before scanning.
    func confirmServerSelection(_ servers: [ServerRef]) {
        guard !servers.isEmpty else { return }
        Analytics.track(.connectServerPickerConfirmed(backend: .plex, serverCount: servers.count))
        completePlexSignIn(token: token, servers: servers)
        needsServerSelection = false
        // Held from here, not inside the task: the picker is gone this frame and the load has not started (N-107).
        firstLoadHolds += 1
        Task {
            defer { firstLoadHolds -= 1 }
            await presentLibrarySelectionOrScan()
        }
    }

    // MARK: - Library selection (I-054)

    /// Step 3 of sign-in: after servers are chosen, read every section across them and
    /// either show the onboarding picker or, when there's only one section (or none
    /// could be read), go straight to the scan, existing single-library accounts see
    /// no new screen. Resets to "every section on" for this sign-in: a deselection is a
    /// Settings-time choice from here on, not something carried in from whatever was
    /// last connected on this device.
    func presentLibrarySelectionOrScan() async {
        // Signed in, no channels and no load yet while the libraries are read: the loading splash,
        // not NO CHANNELS FOUND (N-107; seen after a Jellyfin sign-in on the simulator).
        firstLoadHolds += 1
        defer { firstLoadHolds -= 1 }
        // That splash needs a headline too: with one, the loading screen shows the step rail and START OVER from the
        // first frame. Without one it is the bare logo, and a server that stops answering after sign-in (60 s per
        // request for Emby and Jellyfin, a request per server for Plex) would leave the viewer no way out.
        // START OVER and a disconnect move the library session on, so a read they abandoned can tell, when its server
        // finally answers, that a later sign-in owns the screen now: it must not clear that sign-in's headline or act
        // on its own stale list.
        let session = librarySessionGeneration
        let headline = "FINDING YOUR SERVERS..."
        loadingMessage = headline
        defer { if librarySessionGeneration == session, loadingMessage == headline { loadingMessage = "" } }
        // Owed from here: the sign-in is already saved, so a relaunch before the choice is made must come back here.
        LibrarySectionSelectionStore.pickOwed = true
        // A relaunch that resumes an owed pick is not a new sign-in: whatever is saved stays (a viewer may have
        // set libraries in Settings after a relaunch that could not read the list).
        if !isResumingLibraryPick {
            deselectedLibrarySectionKeys = []
            LibrarySectionSelectionStore.save(deselectedLibrarySectionKeys)
            includedHiddenLibrarySectionKeys = []
            LibrarySectionSelectionStore.saveIncludedHidden(includedHiddenLibrarySectionKeys)
        }

        let sections = await loadAllLibrarySections()
        // START OVER or a disconnect while the libraries were being read: nothing is signed in to choose for, or a
        // newer sign-in is choosing for itself.
        guard hasCredentials, librarySessionGeneration == session else { return }
        availableLibrarySections = sections

        // A hidden library is always worth a screen, even alone: it starts off, so without the
        // picker nothing would be scanned and nothing would offer it.
        guard sections.count > 1 || sections.contains(where: \.isHidden) else {
            // Nothing to choose (or sections couldn't be read right after sign-in,
            // loadLibrary will raise its own connection error if the server is
            // genuinely unreachable, so a transient read failure here shouldn't block
            // the user on a screen with nothing on it).
            // A relaunch that could not read the sections at all keeps the choice owed for the next one.
            if !sections.isEmpty || !isResumingLibraryPick { LibrarySectionSelectionStore.pickOwed = false }
            await loadLibrary()
            await prepareGuideForHandOff()
            return
        }

        pendingLibrarySections = sections
        needsLibrarySelection = true
    }

    /// Reads every library section across every currently selected server (or the raw
    /// `serverURL`/`token` pair when no structured server list exists, e.g. demo/App
    /// Review repro). Shared by onboarding and by Settings' refresh.
    func loadAllLibrarySections() async -> [LibrarySectionRef] {
        var collected: [LibrarySectionRef] = []
        if selectedServers.isEmpty {
            if let sections = try? await apiForServer(nil).loadSections() {
                collected = sections.map {
                    LibrarySectionRef(serverID: "", serverName: serverName, sectionKey: $0.key, title: $0.title, type: $0.type, isHidden: $0.hidden)
                }
            }
        } else {
            for server in selectedServers {
                guard let sections = try? await apiForServer(server).loadSections() else { continue }
                collected.append(contentsOf: sections.map {
                    LibrarySectionRef(serverID: server.machineIdentifier, serverName: server.name, sectionKey: $0.key, title: $0.title, type: $0.type, isHidden: $0.hidden)
                })
            }
        }
        return collected
    }

    /// The onboarding library-selection screen confirmed a choice: persist which
    /// sections stay off, then run the first scan, which will skip them entirely
    /// (see `excludedSectionKeys(forServerID:)` and each backend's `loadLibrary`).
    func confirmLibrarySelection(includedIDs: Set<String>) {
        let excluded = pendingLibrarySections.filter { !includedIDs.contains($0.id) }
        // A hidden library follows its own opt-in set while it is off by default; every other
        // section, and a hidden one when the default is on, follows the opt-out set.
        let optIn = pendingLibrarySections.filter { $0.isHidden && hiddenLibrariesAreOptIn }
        includedHiddenLibrarySectionKeys = Set(optIn.filter { includedIDs.contains($0.id) }.map(\.id))
        LibrarySectionSelectionStore.saveIncludedHidden(includedHiddenLibrarySectionKeys)
        let optIns = Set(optIn.map(\.id))
        deselectedLibrarySectionKeys = Set(excluded.map(\.id).filter { !optIns.contains($0) })
        LibrarySectionSelectionStore.save(deselectedLibrarySectionKeys)
        Analytics.track(.connectLibrarySelectionConfirmed(
            backend: analyticsBackend,
            sectionCount: pendingLibrarySections.count,
            // What the viewer turned off: a hidden library that simply stayed off is not an exclusion.
            excludedCount: excluded.filter { !optIns.contains($0.id) }.count
        ))
        needsLibrarySelection = false
        pendingLibrarySections = []
        LibrarySectionSelectionStore.pickOwed = false
        firstLoadHolds += 1
        Task {
            defer { firstLoadHolds -= 1 }
            await loadLibrary()
            await prepareGuideForHandOff()
        }
    }

    /// Launch, after the saved sign-in is read: a sign-in that ended at CHOOSE YOUR LIBRARIES (the app was closed
    /// there) still owes the viewer that choice. Reads the libraries again and shows the picker, or scans when there
    /// is nothing left to choose. Returns true when it took over the launch.
    func resumeLibraryPickIfOwed() async -> Bool {
        guard hasCredentials, LibrarySectionSelectionStore.pickOwed else { return false }
        isResumingLibraryPick = true
        // presentLibrarySelectionOrScan puts up the FINDING YOUR SERVERS... headline, so the step rail and START OVER
        // show straight away, and clears it only while this sign-in still owns the screen.
        defer { isResumingLibraryPick = false }
        await presentLibrarySelectionOrScan()
        return true
    }

    /// The one place a Plex sign-in is committed. Selecting servers used to be the only
    /// step, which persisted the server list but never the account token, so every sign-in
    /// made after May 2026 lived only in memory and vanished on relaunch.
    func completePlexSignIn(token authToken: String, servers: [ServerRef]) {
        token = authToken
        backendKind = .plex
        setSelectedServers(servers)
        saveCredentials()
    }

    /// Include/exclude a server from Settings, then rescan. Won't remove the last server.
    func toggleServer(_ server: ServerRef) {
        let wasIncluded = selectedServers.contains(where: { $0.machineIdentifier == server.machineIdentifier })
        if wasIncluded {
            guard selectedServers.count > 1 else { return }
            setSelectedServers(selectedServers.filter { $0.machineIdentifier != server.machineIdentifier })
        } else {
            setSelectedServers(selectedServers + [server])
        }
        // Server identity is deliberately absent — a `true`/`false` toggle is enough
        // to see how often the row is used; the machine identifier is not analytics data.
        Analytics.track(.settingChanged(key: "server", value: wasIncluded ? "false" : "true"))
        markLibraryChoiceChanged()
        beginLoadInPlace(.changing)
        Task { await loadLibrary() }
    }

    /// Re-query plex.tv for reachable servers so Settings can show servers the user
    /// previously deselected (and pick up newly added ones).
    func refreshAvailableServers() async {
        guard !token.isEmpty else { return }
        if let result = try? await PlexAPIService.discoverServers(token: token) {
            availableServers = result.reachable.map {
                ServerRef(machineIdentifier: $0.machineIdentifier, name: $0.name, baseURL: $0.bestReachableURI, owned: $0.owned, token: $0.token)
            }
        }
    }

    // MARK: - Library selection, Settings (I-054)

    /// Re-reads every library section on every currently selected server, so Settings
    /// can show the full set, including one picked off during onboarding, and
    /// toggling it back on works without a relaunch. Mirrors `refreshAvailableServers`.
    func refreshAvailableLibrarySections() async {
        guard hasCredentials, !isDemoMode else { return }
        availableLibrarySections = await loadAllLibrarySections()
    }

    /// Sections to show in Settings.
    var librarySectionsForSettings: [LibrarySectionRef] { availableLibrarySections }

    /// Libraries the user hides from the Jellyfin home screen start off and are switched on by the
    /// viewer (`LibrarySectionSelectionStore.hiddenSectionsOnByDefault`); with the default on they
    /// follow the same opt-out set as every other section.
    var hiddenLibrariesAreOptIn: Bool { !hiddenSectionsOnByDefault }

    func isLibrarySectionDeselected(_ section: LibrarySectionRef) -> Bool {
        if section.isHidden, hiddenLibrariesAreOptIn {
            return !includedHiddenLibrarySectionKeys.contains(section.id)
        }
        return deselectedLibrarySectionKeys.contains(section.id)
    }

    /// Whether this section starts on in the onboarding picker.
    func librarySectionStartsOn(_ section: LibrarySectionRef) -> Bool {
        !(section.isHidden && hiddenLibrariesAreOptIn)
    }

    /// The raw keys of the sections a scan of one server does not read: the ones the viewer turned off,
    /// and the libraries the user hides from the Jellyfin home screen that the viewer has not switched
    /// on (the Jellyfin scan applies the same rule itself; this is for the code that reads sections
    /// without scanning them, like the collection sweep).
    func sectionKeysLeftOutOfScan(_ sections: [PlexSection], forServerID serverID: String) -> Set<String> {
        var leftOut = excludedSectionKeys(forServerID: serverID)
        if hiddenLibrariesAreOptIn {
            let switchedOn = includedHiddenSectionKeys(forServerID: serverID)
            for section in sections where section.hidden && !switchedOn.contains(section.key) {
                leftOut.insert(section.key)
            }
        }
        return leftOut
    }

    /// The hidden libraries of one server the viewer switched on, as the raw section keys a
    /// backend's `loadLibrary` knows them by (the same prefix handling as `excludedSectionKeys`).
    func includedHiddenSectionKeys(forServerID serverID: String) -> Set<String> {
        let prefix = LibrarySectionRef.storageKey(serverID: serverID, sectionKey: "")
        return Set(includedHiddenLibrarySectionKeys.compactMap { key -> String? in
            guard key.hasPrefix(prefix) else { return nil }
            return String(key.dropFirst(prefix.count))
        })
    }

    /// How many of the sections Settings currently knows about are turned on. Backs
    /// the "keep at least one on" guard, the same one `toggleServer` already has for
    /// servers, same reasoning: turning the last one off leaves nothing to scan.
    var enabledLibrarySectionCount: Int {
        librarySectionsForSettings.filter { !isLibrarySectionDeselected($0) }.count
    }

    /// Section keys to leave out of the scan for one specific server, the raw,
    /// unprefixed `PlexSection.key` values a backend's `loadLibrary` expects, not
    /// `LibrarySectionRef.id`. Used at every scan call site (the main library load and
    /// the lighter collections sweep) so a deselected section is skipped by both.
    func excludedSectionKeys(forServerID serverID: String) -> Set<String> {
        let prefix = LibrarySectionRef.storageKey(serverID: serverID, sectionKey: "")
        return Set(deselectedLibrarySectionKeys.compactMap { key -> String? in
            guard key.hasPrefix(prefix) else { return nil }
            return String(key.dropFirst(prefix.count))
        })
    }

    /// Include/exclude one library section from Settings, then rescan. Mirrors
    /// `toggleServer`: won't turn off the last enabled section, saves the guide without a
    /// newly excluded section's items (`markLibraryChoiceChanged`), and reloads so a newly
    /// re-included section is fetched again.
    func toggleLibrarySection(_ section: LibrarySectionRef) {
        let wasOn = !isLibrarySectionDeselected(section)
        if wasOn {
            guard enabledLibrarySectionCount > 1 else { return }
        }
        if section.isHidden, hiddenLibrariesAreOptIn {
            if wasOn { includedHiddenLibrarySectionKeys.remove(section.id) }
            else { includedHiddenLibrarySectionKeys.insert(section.id) }
            LibrarySectionSelectionStore.saveIncludedHidden(includedHiddenLibrarySectionKeys)
        } else {
            if wasOn { deselectedLibrarySectionKeys.insert(section.id) }
            else { deselectedLibrarySectionKeys.remove(section.id) }
            LibrarySectionSelectionStore.save(deselectedLibrarySectionKeys)
        }
        // A choice made in Settings is the choice: the picker is no longer owed at the next launch.
        LibrarySectionSelectionStore.pickOwed = false
        Analytics.track(.settingChanged(key: "library_section", value: wasOn ? "false" : "true"))
        markLibraryChoiceChanged()
        // A different set of libraries is a different library: a scan already running (an
        // earlier toggle's, or a refresh) must not land the old set or save it (N-016).
        invalidateInFlightLibraryLoads()
        beginLoadInPlace(.changing)
        Task { await loadLibrary() }
    }

    /// A library or server switch (#406): until a read for it finishes, it is owed a read (at most once an hour after
    /// the first), and the guide in memory, which may still hold what was switched off, is saved without it, at once, so
    /// a relaunch while the read is out or failing opens on a guide that never holds a switched-off library.
    func markLibraryChoiceChanged() {
        libraryChoiceMark = LibraryChoiceMark(markedAt: Int(libraryClock().timeIntervalSince1970), triedAt: nil)
        guideHoldsOldLibraryChoice = !allItems.isEmpty
        // What a half-finished earlier scan kept is for the old choice: the read for the new one starts clean, as clear() did.
        if guideHoldsOldLibraryChoice { saveLibrarySnapshotIfNeeded(); LibraryScanProgressStore.clearAll() } else { LibrarySnapshotStore.clear() }
    }

    /// Display name for a channel id, whether or not it has enough content to air.
    /// Falls back to the full config so channels dropped for low content still resolve.
    func channelName(for id: Int) -> String? {
        allChannels.first(where: { $0.id == id })?.name
            ?? channelConfigChannels.first(where: { $0.id == id })?.name
    }

    /// The channel's full definition (rules, color, minItems) whether or not it currently
    /// has enough content to air. Same fallback as `channelName`, for Settings' "why is
    /// this channel off the air" explainer (I-004), which needs the rules of channels
    /// `allChannels` already dropped.
    func channelDefinition(for id: Int) -> Channel? {
        allChannels.first(where: { $0.id == id })
            ?? channelConfigChannels.first(where: { $0.id == id })
    }

    /// Every channel in a bundle (config order), flagged by whether it currently has
    /// enough content to air. Lets Settings show the full lineup and mark missing ones.
    func bundleChannelAvailability(for bundle: ChannelBundle) -> [(id: Int, name: String, hasContent: Bool)] {
        let availableIDs = Set(allChannels.map(\.id))
        return bundle.channelIDs.compactMap { id in
            guard let name = channelName(for: id) else { return nil }
            return (id, name, availableIDs.contains(id))
        }
    }

    /// Servers to show in the Settings list: everything discovered, plus any selected
    /// server discovery didn't return this time (so it can still be toggled off).
    var serversForSettings: [ServerRef] {
        var seen = Set<String>()
        var result: [ServerRef] = []
        for server in availableServers + selectedServers {
            if seen.insert(server.machineIdentifier).inserted {
                result.append(server)
            }
        }
        return result
    }

    /// Stable form for Plex base URL (discovery sometimes returns a trailing slash).
    private static func normalizePlexServerURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func clearCredentials() {
        // The last playback failure belongs to the sign-in that is ending. Settings kept
        // showing it under the next one (PlaybackDiagnostics.clear was never called).
        PlaybackDiagnostics.clear()
        // A deliberate sign-out (or a proven-dead token) must not read as "the device lost
        // your sign-in" on the next launch.
        AppDefaults.standard.removeObject(forKey: Self.hasHeldSignInMarkerKey)
        signInLossDiagnostic = nil
        credentialStore.delete(key: "plex_server_url")
        credentialStore.delete(key: "plex_token")
        credentialStore.delete(key: Self.serversKey)
        credentialStore.delete(key: Self.backendKindKey)
        credentialStore.delete(key: Self.jellyfinUserIdKey)
        LibrarySectionSelectionStore.pickOwed = false
        serverURL = ""
        token = ""
        serverName = ""
        selectedServers = []
        availableServers = []
        backendKind = .plex
        jellyfinUserId = ""
        LibrarySnapshotStore.clear()
        // Any library scan still running was started for the sign-in that just ended. It
        // must not land its items, channels or snapshot in whatever is signed in next.
        invalidateInFlightLibraryLoads()
    }

    /// A Plex token alone is a sign-in: servers are rediscovered from plex.tv whenever the
    /// saved list is missing. Jellyfin and Emby tokens are per-server, so they need the URL.
    var hasCredentials: Bool {
        if isDemoMode { return true }
        guard !token.isEmpty else { return false }
        return backendKind == .plex || !selectedServers.isEmpty || !serverURL.isEmpty
    }

    /// Rebuilds the server list from plex.tv when the saved one is gone. Returns false when
    /// nothing reachable was found; the sign-in is kept either way.
    func recoverPlexServersIfNeeded() async -> Bool {
        guard backendKind == .plex, !token.isEmpty, selectedServers.isEmpty else { return true }
        print("[Plex90] AUTH: saved server list missing, rediscovering from plex.tv")
        do {
            let result = try await PlexAPIService.discoverServers(token: token)
            let servers = result.reachable.map {
                ServerRef(machineIdentifier: $0.machineIdentifier, name: $0.name, baseURL: $0.bestReachableURI, owned: $0.owned, token: $0.token)
            }
            guard !servers.isEmpty else {
                errorMessage = result.totalServers == 0
                    ? "Signed in, but no Plex Media Server was found on your account."
                    : "Signed in, but couldn't reach your Plex server from this network (\(result.totalServers) found, none reachable). Make sure it's running, then Retry."
                return false
            }
            setSelectedServers(servers)
            saveCredentials()
            return true
        } catch {
            errorMessage = "Signed in, but couldn't reach plex.tv to find your servers. Check your connection and Retry."
            return false
        }
    }

    /// Activates a static demo experience: bundled sample channels, no network calls.
    /// Used as an App Store review fallback so reviewers can evaluate the UI even when
    /// they can't (or won't) connect to a real Plex Media Server.
    func enterDemoMode() {
        // Wipe any half-finished auth state
        cancelPINAuth()
        dismissPlexConnectHelp()
        errorMessage = nil
        authError = nil
        lastFailureDiagnostic = nil
        justAuthenticated = false

        isDemoMode = true
        // Every subsequent signal on this device is tagged demo=true so the dashboard
        // can filter demo-mode exploration out of the real usage stats.
        Analytics.setDemoMode(true)
        serverName = "Demo"
        isConnected = true
        isLoading = false

        let demoChannels = DemoData.channels()
        allChannels = demoChannels
        channels = WeatherChannel.lineup(demoChannels, on: weatherChannelApplies)
        allItems = demoChannels.flatMap { $0.itemPool }
        // `-uiTestGuideStripes` only: the demo channels in demo packages, for the guide's package stripes.
        if DemoData.guideStripesFixtureRequested {
            bundles = DemoData.guideStripeBundles(for: demoChannels)
            enabledBundleIDs = Set(bundles.map(\.id))
            applyBundleFilter()
        }

        // The test-only start channel (-uiTestStartOnChannel) wins, then `channelToOpenFirst`
        // (the remembered channel when OPEN ON LAST CHANNEL applies, else the first channel).
        if currentChannel == nil, let first = DemoData.startChannel(in: channels) ?? channelToOpenFirst {
            selectChannel(first)
        }

        // Test-only: layer an enriched sample library over the demo so the FRANCHISES
        // package has something to find. See DemoData.franchiseFixture.
        if DemoData.franchiseFixtureRequested {
            Task { await installFranchiseFixture() }
        }
    }

    // MARK: - Connection

    func testConnection() async {
        errorMessage = nil
        do {
            let name = try await api.testConnection()
            serverName = name
            isConnected = true
            saveCredentials()
        } catch let api as PlexAPIService.APIError {
            isConnected = false
            errorMessage = Self.userFacingPlexAPIServiceError(api, justAuthenticated: justAuthenticated, backend: backendKind)
            lastFailureDiagnostic = diagnosticString(for: api)
        } catch {
            isConnected = false
            errorMessage = "Could not connect. Check URL and token."
        }
    }

    // MARK: - Unauthorized handling

    static let lastSignOutNoticeKey = "nostalgex_last_signout_notice"

    /// A 401 during a library load never costs the user their sign-in. Relay tunnels,
    /// reverse proxies, servers coming out of sleep, and plex.tv hiccups all answer 401 for
    /// a healthy token, and every automatic sign-out this app ever shipped was eventually
    /// traced to one of those. The token stays; the message says what we know, and the
    /// user can Disconnect from Settings if they want a fresh start.
    func resolveUnauthorizedLoadFailure() async {
        let validity: TokenValidity = backendKind == .plex
            ? await PlexAPIService.validateAccountToken(token)
            : .unknown
        print("[Plex90] AUTH: 401 on library load, token \(validity), session kept")
        errorMessage = Self.unauthorizedLoadMessage(tokenValidity: validity, backend: backendKind)
        lastFailureDiagnostic = "\(lastFailureDiagnostic ?? "401") · token \(validity) · session kept"
    }

    static func unauthorizedLoadMessage(tokenValidity: TokenValidity, backend: MediaBackendKind) -> String {
        switch tokenValidity {
        case .valid:
            return "Your Plex account is still signed in, but the server refused the request. It may still be waking up, or a proxy in front of it returned 401. Try again in a moment."
        case .invalid:
            return "Plex reports this sign-in is no longer valid. Your saved sign-in was kept. To start fresh, open Settings, choose Disconnect, then connect again."
        case .unknown:
            return backend == .plex
                ? "Your server refused the request and plex.tv couldn't be reached to confirm your sign-in. Your sign-in has been kept. Try again once the server is awake and online."
                : "Your server refused the request. Your sign-in has been kept. Try again once the server is awake and online; if it keeps happening, open Settings and choose Disconnect, then sign in again."
        }
    }

    /// Maps client errors surfaced during library loads and connection checks.
    ///
    /// `PlexAPIService.APIError` is the shared error type for all three backends, so the
    /// copy has to be told which server the user actually connected to. Without `backend`
    /// an Emby user whose scan 404s is told to check Plex's Remote Access setting, which
    /// sends them looking at the wrong server (reported 2026-10-08 during the #6 triage).
    ///
    /// `justAuthenticated=true` means we're seeing this error on the first library load
    /// after a fresh sign-in. In that case `.unauthorized` is NOT a session expiry —
    /// it almost always means the account lacks library access on the discovered server.
    /// The reworded message keeps reviewers (and users) from being told their session
    /// expired on the very screen they just signed in from.
    static func userFacingPlexAPIServiceError(
        _ error: PlexAPIService.APIError,
        justAuthenticated: Bool = false,
        backend: MediaBackendKind = .plex
    ) -> String {
        let server = backend.displayName
        switch error {
        case .unauthorized:
            if justAuthenticated {
                switch backend {
                case .plex:
                    return "Signed in, but this account can't access libraries on the discovered Plex server. Open Plex (Settings → Users & Sharing) and confirm this user has library access, then try again."
                case .jellyfin, .emby:
                    return "Signed in, but this account can't access any libraries on your \(server) server. Open the \(server) dashboard, find this user, and confirm they have access to at least one library, then try again."
                }
            }
            return "Session expired. Please reconnect in Settings."
        case .invalidResponse:
            return "Invalid reply from \(server). Disconnect and reconnect in Settings."
        case .noReachableServer:
            switch backend {
            case .plex:
                return "Signed in, but no Plex server was reachable. Confirm Plex is running and Remote Access is enabled, then try again."
            case .jellyfin, .emby:
                return "Signed in, but your \(server) server stopped answering. Confirm it is running and reachable at the address you entered, then try again."
            }
        case .httpFailure(let code):
            switch backend {
            case .plex:
                return "Plex (or your network path) returned HTTP \(code). If you use a reverse proxy or custom domain, confirm it proxies /library and /identity without injecting a login page. Then reconnect."
            case .jellyfin, .emby:
                return "\(server) (or your network path) returned HTTP \(code). If you use a reverse proxy or custom domain, confirm it passes the \(server) API through without injecting a login page. Check that the address includes the right port, then reconnect."
            }
        case .receivedMarkupInsteadOfJSON:
            return "This \(server) URL returned a web page instead of the data the app expects. That usually means a proxy, a captive portal, or the wrong hostname or port. Disconnect in Settings, sign in again, or open \(server) using the server's LAN address."
        }
    }

    /// Short, monospaced diagnostic for the failure screen. Server URL + HTTP code or short
    /// reason. Designed to be readable in a rejection screenshot so we can debug remotely.
    func diagnosticString(for error: PlexAPIService.APIError) -> String {
        let host = URL(string: serverURL)?.host ?? (serverURL.isEmpty ? "no server" : serverURL)
        switch error {
        case .unauthorized:                       return "\(host) · 401 unauthorized"
        case .invalidResponse:                    return "\(host) · invalid response"
        case .noReachableServer:                  return "discovery · no candidate reachable"
        case .httpFailure(let code):              return "\(host) · HTTP \(code)"
        case .receivedMarkupInsteadOfJSON(let c): return "\(host) · HTTP \(c) markup"
        }
    }

    /// `serverURL` is the address the load used: the message names the viewer's own network
    /// only for a server that is on it. A remote server (or an address that isn't known) is
    /// told to check the server, not the Apple TV's network.
    static func userFacingLoadLibraryError(_ error: Error, backend: MediaBackendKind = .plex, serverURL: String = "") -> String {
        if let apiErr = error as? PlexAPIService.APIError {
            return userFacingPlexAPIServiceError(apiErr, backend: backend)
        }
        if let stalled = error as? LibraryLoadStalled {
            // Nothing usable came back, so there is no guide to fall back on. Say what
            // happened and what to check, not "failed to load library".
            return stalled.userInitiated
                ? "Stopped waiting. Nothing had come back from your server, so no channels were built. Retry when the connection looks better."
                : "Your server stopped sending data partway through the scan and never resumed. Check that it is awake and reachable on this network, then Retry."
        }
        if error is DecodingError {
            return "Your server returned unexpected data. Update your media server software, or disconnect and reconnect in Settings."
        }
        let urlErr = error as? URLError
            ?? ((error as NSError).underlyingErrors.first as? URLError)
        if let urlErr {
            switch urlErr.code {
            case .timedOut:
                return "Timed out loading your library. Large libraries can need a second attempt, so press RETRY. If it keeps timing out, use Settings to pick a closer server address."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost:
                if PlexAPIService.isLikelyLocalAddress(serverURL) {
                    return "Can't reach the server address saved on this device. Open Settings and reconnect while on the same network as your server."
                }
                return urlErr.code == .networkConnectionLost
                    ? "The connection to your server dropped while the library was loading. Check that the server is online, then Retry."
                    : "Can't reach your server from here. Check that it is online and that remote access is turned on, then Retry."
            case .notConnectedToInternet:
                return "No internet connection. Check Wi‑Fi, then Retry."
            case .cancelled:
                return "Failed to load library. Check that your server is running and reachable."
            default:
                break
            }
        }
        return "Failed to load library. Check that your server is running and reachable."
    }

    // MARK: - PIN Auth

    func startPINAuth() {
        if isUITestInstantAuth {
            authError = nil
            isAuthInProgress = true
            pinCode = "TEST"
            pinID = 1

            // Simulate an immediate successful auth.
            token = "TEST_TOKEN"
            serverURL = "https://example.com"
            saveCredentials()
            isAuthInProgress = false
            pinCode = ""

            Task { await loadLibrary() }
            return
        }

        pinPollTask?.cancel()
        authError = nil
        dismissPlexConnectHelp()
        isAuthInProgress = true
        pinCode = ""
        currentAuthAttempt = (.plex, .pin)
        Analytics.track(.connectStarted(backend: .plex, method: .pin))
        if Self.uiTestPlexDiscoveryFixture != nil {
            // UI tests: no code to link, straight to the discovery the fixture answers.
            pinPollTask = Task {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                await runPlexDiscovery(token: "ui-test-fixture")
            }
            return
        }
        pinPollTask = Task {
            // An Apple TV that just woke up can have no route yet; that fails instantly
            // rather than timing out, so a single attempt flashed the PIN screen and bounced
            // the user straight to an error. Retry transient failures before giving up.
            var lastError: Error?
            for attempt in 0 ..< Self.pinRequestAttempts {
                do {
                    let grant = try await PlexAPIService.requestPIN()
                    guard !Task.isCancelled else { return }
                    pinID = grant.id
                    pinCode = grant.code
                    startPolling(lifetime: Self.plexPINLifetime(expiresIn: grant.expiresIn))
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    lastError = error
                    print("[Plex90] AUTH: PIN request attempt \(attempt + 1) failed: \(error)")
                    guard Self.isTransientPINRequestError(error), attempt < Self.pinRequestAttempts - 1 else { break }
                    try? await Task.sleep(for: .seconds(attempt + 1))
                    guard !Task.isCancelled else { return }
                }
            }
            isAuthInProgress = false
            currentAuthAttempt = nil
            Analytics.track(.connectFailed(backend: .plex, reason: "pin_request_failed"))
            authError = Self.pinRequestFailureMessage(lastError)
        }
    }

    static let pinRequestAttempts = 4

    /// How long to wait for a Plex code to be approved: as long as plex.tv keeps it (900 s
    /// today). It was a fixed five minutes, so someone slow at plex.tv/link could approve a
    /// code the TV had already dropped (N-007). A reply with no usable
    /// `expiresIn` keeps the old five minutes; the cap stops a bad value waiting for hours.
    static let plexPINFallbackLifetime: TimeInterval = 300
    static let plexPINMaxLifetime: TimeInterval = 1800
    static func plexPINLifetime(expiresIn: Int?) -> TimeInterval {
        guard let expiresIn, expiresIn > 0 else { return plexPINFallbackLifetime }
        return min(TimeInterval(expiresIn), plexPINMaxLifetime)
    }

    /// Shown on the picker when a Plex code runs out. The picker is where the
    /// viewer lands, so the line names the button that gets a new code.
    static let plexCodeExpiredMessage = "The code expired. Press CONNECT TO PLEX for a new one."

    /// Shown on the Jellyfin password screen when a Quick Connect code runs out. That screen
    /// has USE QUICK CONNECT and the password fields, so the line names both.
    static let quickConnectCodeExpiredMessage = "The code expired. Press USE QUICK CONNECT for a new one, or sign in with your password."

    static func isTransientPINRequestError(_ error: Error) -> Bool {
        if let api = error as? PlexAPIService.APIError {
            if case .httpFailure(let code) = api { return (500...599).contains(code) }
            return false
        }
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut,
             .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    /// "Could not reach" hid every cause behind one line. The one that cost a user days:
    /// tvOS refusing a plain http:// URL outside the private LAN ranges (a Tailscale or
    /// other VPN address), which the app reported exactly like a dead server.
    static func serverUnreachableMessage(_ error: Error, backend: String) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .appTransportSecurityRequiresSecureConnection:
                return "tvOS blocked the plain http:// address (ATS error -1022). Update Nostalgex, or use https:// if you are on an older build."
            case .cannotFindHost, .dnsLookupFailed:
                return "Could not find that host. Check the address."
            case .cannotConnectToHost:
                return "Nothing answered at that address and port. Check the port (Jellyfin and Emby default to 8096)."
            case .timedOut:
                return "The \(backend) server took too long to answer. Check the address, or that the Apple TV can reach it."
            case .notConnectedToInternet, .networkConnectionLost:
                return "No network. Check the Apple TV's connection."
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .secureConnectionFailed:
                return "The server's HTTPS certificate is not trusted by the Apple TV (error \(urlError.code.rawValue))."
            default:
                return "Could not reach the \(backend) server (error \(urlError.code.rawValue)). Check the address."
            }
        }
        return "Could not reach the \(backend) server. Check the address."
    }

    static func pinRequestFailureMessage(_ error: Error?) -> String {
        if let api = error as? PlexAPIService.APIError, case .httpFailure(let code) = api {
            if code == 429 {
                return "plex.tv is rate-limiting sign-in requests from this device. Wait a minute, then press CONNECT TO PLEX again."
            }
            return "plex.tv returned an error (HTTP \(code)). Try again in a moment."
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "No internet connection. Check the Apple TV's Wi‑Fi or Ethernet, then press CONNECT TO PLEX again."
            case .timedOut:
                return "plex.tv took too long to respond. Check your connection, then press CONNECT TO PLEX again."
            default:
                return "Could not reach plex.tv (error \(urlError.code.rawValue)). Check your connection, then press CONNECT TO PLEX again."
            }
        }
        return "Could not reach plex.tv. Check your connection, then press CONNECT TO PLEX again."
    }

    func cancelPINAuth() {
        // Report cancel BEFORE clearing currentAuthAttempt so the signal names the
        // sign-in the user backed out of. `wasInFlight` gate avoids sending a cancel
        // for `startPINAuth()` -> immediate-failure paths that already fired failed.
        let wasInFlight = isAuthInProgress
        if wasInFlight, let attempt = currentAuthAttempt {
            Analytics.track(.connectCancelled(backend: attempt.backend, method: attempt.method))
        }
        currentAuthAttempt = nil
        pinPollTask?.cancel()
        pinPollTask = nil
        isAuthInProgress = false
        pinCode = ""
        pinID = 0
        jellyfinQuickConnectCode = ""
        isDiscoveringServers = false
        authError = nil
    }

    /// Force a fresh library scan: pulls everything from the server again. Use when the user wants to pick up library
    /// changes without signing out. The saved guide stays on disk until the read replaces it (I-162): a RESCAN that
    /// fails, is cancelled, or dies with the app keeps it, and RESCAN can be asked for again.
    func rescanLibrary() async {
        guard hasCredentials else { return }
        Analytics.track(.settingChanged(key: "rescan", value: "tapped"))
        DailyManifestStore.clearAll(credentialFingerprint: scheduleCredentialFingerprint)
        // A fresh read of every library: sections an unfinished load kept are not reused (on Jellyfin and Emby a title
        // added since would stay missing for up to an hour). The saved guide is kept until the read replaces it.
        LibraryScanProgressStore.clearAll()
        beginLoadInPlace(.loading)
        await loadLibrary()
    }

    func disconnect() {
        Analytics.track(.settingChanged(key: "disconnect", value: "tapped"))
        // Fold accumulated watch time into one final playback.stopped before the
        // tracker is torn down. Otherwise every disconnect drops the last session's
        // seconds on the floor.
        emitPlaybackStoppedForActiveSession()
        currentPlaybackDelivery = nil
        playbackReadyReported = false
        let outgoing = playbackTracker
        playbackTracker = nil
        outgoing?.stop()
        cancelPINAuth()
        dismissPlexConnectHelp()
        invalidatePlaybackAttempt()
        cancellables.removeAll()
        stopActiveTranscodeIfNeeded()
        player?.pause()
        player = nil
        isVideoPlaying = false
        currentChannel = nil
        currentItem = nil
        playbackState = .idle
        isFullScreen = false
        // The channel belongs to the lineup just left (OPEN ON LAST CHANNEL, I-017).
        LaunchChannelMemory.clear()
        channels = []
        allChannels = []
        allItems = []
        skippedNoRuntimeCount = 0
        libraryCoverageTask?.cancel()
        libraryCoverageTask = nil
        libraryCoverageKey = nil
        libraryCoverage = nil
        // Collection rows hold resolved items from the old server; a later materialise
        // would put them straight back into the guide.
        collectionScanTask?.cancel()
        collectionScanTask = nil
        enrichmentRefillTask?.cancel()
        enrichmentRefillTask = nil
        bundleBuildTask?.cancel()
        bundleBuildTask = nil
        pendingBundleBuildIDs = []
        buildingBundleIDs = []
        discoveredCollections = []
        isLibraryStale = false
        libraryScanFieldsVersion = nil
        // The gaps the last sign-in's reads were keeping go with it (I-162).
        scanGapLedger = ScanGapLedger()
        scanGapLedger.save()
        // So does a library or server switch it had not read yet (#406).
        libraryChoiceMark = nil
        guideHoldsOldLibraryChoice = false
        // Today's schedules for the outgoing sign-in go with it. Computed before
        // clearCredentials resets the backend, or this would name the wrong directory.
        DailyManifestStore.clearAll(credentialFingerprint: scheduleCredentialFingerprint)
        // A load running in front of the guide belonged to the sign-in that just ended.
        guideLoadInPlace = nil
        guideLoadDetail = ""
        clearGuideReady()
        clearCredentials()
        serverName = ""
        isConnected = false
        justAuthenticated = false
        lastFailureDiagnostic = nil
        isDemoMode = false
        // Real backend from here on out; keep the analytics context in sync.
        Analytics.setDemoMode(false)
    }

    private func startPolling(lifetime: TimeInterval = AppState.plexPINFallbackLifetime) {
        let id = pinID
        let deadline = Date().addingTimeInterval(lifetime)
        func expire() {
            Analytics.track(.connectCodeExpired(backend: .plex, method: .pin))
            authError = Self.plexCodeExpiredMessage
            isAuthInProgress = false
            currentAuthAttempt = nil
        }
        pinPollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                if Date() >= deadline {
                    expire()
                    break
                }
                do {
                    if let authToken = try await PlexAPIService.checkPIN(id: id) {
                        await runPlexDiscovery(token: authToken)
                        break
                    }
                } catch PlexAPIService.PINError.expired {
                    // plex.tv dropped the code before our own deadline.
                    guard !Task.isCancelled else { break }
                    expire()
                    break
                } catch {
                    // Network error — keep polling
                }
            }
        }
    }

    /// Finds the account's servers once the code is approved, or again from TRY AGAIN on the
    /// "can't reach" screen. Nothing reachable keeps the token in memory and puts up that
    /// screen (`plexConnectHelp`); the analytics reasons are the same ones as before it.
    func runPlexDiscovery(token authToken: String) async {
        isDiscoveringServers = true
        do {
            let result = try await Self.discoverPlexServers(token: authToken)
            isDiscoveringServers = false
            guard !Task.isCancelled else { return }
            availableServers = result.reachable.map {
                ServerRef(machineIdentifier: $0.machineIdentifier, name: $0.name, baseURL: $0.bestReachableURI, owned: $0.owned, token: $0.token)
            }

            guard !availableServers.isEmpty else {
                // "No server on the account", "only shared servers" and "your server didn't
                // answer" have different fixes, so each gets its own steps.
                plexDiscoveryFailed(token: authToken,
                                    problem: ConnectHelp.plexProblem(totalServers: result.totalServers,
                                                                     ownedServers: result.ownedServers),
                                    reason: "no_reachable_server")
                return
            }

            dismissPlexConnectHelp()
            isAuthInProgress = false
            currentAuthAttempt = nil
            pinCode = ""
            justAuthenticated = true
            lastFailureDiagnostic = nil
            Analytics.track(.connectCompleted(backend: .plex, serverCount: availableServers.count))
            if availableServers.count == 1 {
                completePlexSignIn(token: authToken, servers: availableServers)
                await presentLibrarySelectionOrScan()
            } else {
                // Held in memory until the picker confirms; the token is
                // persisted together with the chosen servers.
                token = authToken
                needsServerSelection = true
            }
        } catch {
            isDiscoveringServers = false
            guard !Task.isCancelled else { return }
            plexDiscoveryFailed(token: authToken, problem: .plexTVUnreachable, reason: "server_discovery_failed")
        }
    }

    private func plexDiscoveryFailed(token authToken: String, problem: ConnectHelp.Problem, reason: String) {
        Analytics.track(.connectFailed(backend: .plex, reason: reason))
        authError = nil
        plexConnectHelp = ConnectHelp(problem)
        pendingPlexDiscoveryToken = authToken
        isAuthInProgress = false
        currentAuthAttempt = nil
        pinCode = ""
    }

    /// TRY AGAIN on the "can't reach" screen: the same sign-in, servers looked for again.
    /// Counted as a new connect attempt (started, then completed or failed), as before.
    func retryPlexDiscovery() {
        guard let authToken = pendingPlexDiscoveryToken, !isAuthInProgress else { return }
        pinPollTask?.cancel()
        authError = nil
        isAuthInProgress = true
        // Set now, not in the task, so the code screen never shows for a frame.
        isDiscoveringServers = true
        pinCode = ""
        currentAuthAttempt = (.plex, .pin)
        Analytics.track(.connectStarted(backend: .plex, method: .pin))
        pinPollTask = Task { await runPlexDiscovery(token: authToken) }
    }

    /// BACK on that screen, a new sign-in, or a success: the held token goes too.
    func dismissPlexConnectHelp() {
        plexConnectHelp = nil
        pendingPlexDiscoveryToken = nil
    }

    private static func discoverPlexServers(token: String) async throws -> PlexAPIService.DiscoveryResult {
        if let fixture = uiTestPlexDiscoveryFixture {
            try? await Task.sleep(for: .seconds(1))
            switch fixture {
            case "shared": return .init(reachable: [], totalServers: 2, ownedServers: 0)
            case "none": return .init(reachable: [], totalServers: 0, ownedServers: 0)
            case "plextv": throw URLError(.notConnectedToInternet)
            default: return .init(reachable: [], totalServers: 1, ownedServers: 1)
            }
        }
        return try await PlexAPIService.discoverServers(token: token)
    }

    /// `-uiTestPlexDiscovery owned|shared|none|plextv`: a Plex sign-in whose discovery fails
    /// that way, with no code to link, so the "can't reach" screen can be walked and shot.
    /// Debug builds under a harness root only; a viewer's Apple TV never fakes a sign-in.
    static var uiTestPlexDiscoveryFixture: String? {
        #if DEBUG
        guard TestLaunchFlags.isolationActive else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-uiTestPlexDiscovery"), flag + 1 < arguments.count else { return nil }
        return arguments[flag + 1]
        #else
        return nil
        #endif
    }

    // MARK: - Jellyfin Auth

    /// Username/password login against a Jellyfin server URL. On success switches the
    /// backend to Jellyfin, persists credentials, and loads the library.
    func authenticateJellyfin(serverURL rawURL: String, username: String, password: String) {
        let url = Self.normalizeJellyfinServerURL(rawURL)
        guard !url.isEmpty else { authError = "Enter your Jellyfin server URL."; return }
        guard !username.isEmpty else { authError = "Enter your Jellyfin username."; return }

        pinPollTask?.cancel()
        authError = nil
        isAuthInProgress = true
        currentAuthAttempt = (.jellyfin, .password)
        Analytics.track(.connectStarted(backend: .jellyfin, method: .password))
        pinPollTask = Task {
            do {
                let (url, result) = try await Self.tryServerCandidates(rawURL) {
                    try await JellyfinAPIService.authenticate(serverURL: $0, username: username, password: password)
                }
                guard !Task.isCancelled else { return }
                await completeJellyfinAuth(serverURL: url, result: result)
            } catch let api as PlexAPIService.APIError {
                guard !Task.isCancelled else { return }
                isAuthInProgress = false
                currentAuthAttempt = nil
                Analytics.track(.connectFailed(backend: .jellyfin, reason: "jellyfin_auth_failed"))
                authError = api == .unauthorized
                    ? "Incorrect username or password."
                    : "Could not reach the Jellyfin server. Check the address."
            } catch {
                guard !Task.isCancelled else { return }
                isAuthInProgress = false
                currentAuthAttempt = nil
                Analytics.track(.connectFailed(backend: .jellyfin, reason: "jellyfin_unreachable"))
                authError = Self.serverUnreachableMessage(error, backend: "Jellyfin")
            }
        }
    }

    /// Quick Connect login: shows a code the user approves in their Jellyfin dashboard,
    /// then polls until approved and exchanges the secret for an access token.
    func startJellyfinQuickConnect(serverURL rawURL: String) {
        let url = Self.normalizeJellyfinServerURL(rawURL)
        guard !url.isEmpty else { authError = "Enter your Jellyfin server URL."; return }

        pinPollTask?.cancel()
        authError = nil
        isAuthInProgress = true
        jellyfinQuickConnectCode = ""
        currentAuthAttempt = (.jellyfin, .quickConnect)
        Analytics.track(.connectStarted(backend: .jellyfin, method: .quickConnect))
        pinPollTask = Task {
            do {
                let (url, initiated) = try await Self.tryServerCandidates(rawURL) {
                    try await JellyfinAPIService.quickConnectInitiate(serverURL: $0)
                }
                guard !Task.isCancelled else { return }
                jellyfinQuickConnectCode = initiated.code

                var attempts = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { break }
                    attempts += 1
                    if attempts > 150 {
                        Analytics.track(.connectCodeExpired(backend: .jellyfin, method: .quickConnect))
                        authError = Self.quickConnectCodeExpiredMessage
                        isAuthInProgress = false
                        currentAuthAttempt = nil
                        jellyfinQuickConnectCode = ""
                        break
                    }
                    let approved = (try? await JellyfinAPIService.quickConnectCheck(serverURL: url, secret: initiated.secret)) ?? false
                    guard approved else { continue }

                    let result = try await JellyfinAPIService.quickConnectAuthenticate(serverURL: url, secret: initiated.secret)
                    guard !Task.isCancelled else { return }
                    await completeJellyfinAuth(serverURL: url, result: result)
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                isAuthInProgress = false
                currentAuthAttempt = nil
                jellyfinQuickConnectCode = ""
                Analytics.track(.connectFailed(backend: .jellyfin, reason: "jellyfin_quick_connect_failed"))
                authError = Self.quickConnectFailureMessage(error)
            }
        }
    }

    /// Shared success path for both Jellyfin auth methods.
    private func completeJellyfinAuth(serverURL url: String, result: JellyfinAPIService.AuthResult) async {
        backendKind = .jellyfin
        token = result.accessToken
        jellyfinUserId = result.userId
        serverURL = url
        serverName = result.serverName

        let machineID = result.serverID.isEmpty ? url : result.serverID
        let ref = ServerRef(machineIdentifier: machineID, name: result.serverName,
                            baseURL: url, owned: true, token: result.accessToken, userId: result.userId)
        availableServers = [ref]

        isAuthInProgress = false
        currentAuthAttempt = nil
        jellyfinQuickConnectCode = ""
        justAuthenticated = true
        lastFailureDiagnostic = nil
        Analytics.track(.connectCompleted(backend: .jellyfin, serverCount: 1))

        setSelectedServers([ref])   // persists selectedServers + syncs primary fields
        saveCredentials()           // persists backendKind, token, serverURL, jellyfinUserId
        await presentLibrarySelectionOrScan()
    }

    // MARK: - Emby Auth

    /// Username/password login against an Emby server URL.
    func authenticateEmby(serverURL rawURL: String, username: String, password: String) {
        let url = Self.normalizeJellyfinServerURL(rawURL)
        guard !url.isEmpty else { authError = "Enter your Emby server URL."; return }
        guard !username.isEmpty else { authError = "Enter your Emby username."; return }

        pinPollTask?.cancel()
        authError = nil
        isAuthInProgress = true
        currentAuthAttempt = (.emby, .password)
        Analytics.track(.connectStarted(backend: .emby, method: .password))
        pinPollTask = Task {
            do {
                let (url, result) = try await Self.tryServerCandidates(rawURL) {
                    try await EmbyAPIService.authenticate(serverURL: $0, username: username, password: password)
                }
                guard !Task.isCancelled else { return }
                await completeEmbyAuth(serverURL: url, result: result)
            } catch let api as PlexAPIService.APIError {
                guard !Task.isCancelled else { return }
                isAuthInProgress = false
                currentAuthAttempt = nil
                Analytics.track(.connectFailed(backend: .emby, reason: "emby_auth_failed"))
                authError = api == .unauthorized
                    ? "Incorrect username or password."
                    : "Could not reach the Emby server. Check the address."
            } catch {
                guard !Task.isCancelled else { return }
                isAuthInProgress = false
                currentAuthAttempt = nil
                Analytics.track(.connectFailed(backend: .emby, reason: "emby_unreachable"))
                authError = Self.serverUnreachableMessage(error, backend: "Emby")
            }
        }
    }

    /// The one place an Emby sign-in is committed. Internal (not private) so the backend
    /// switch test can run the real commit path with a canned auth result.
    func completeEmbyAuth(serverURL url: String, result: EmbyAPIService.AuthResult) async {
        backendKind = .emby
        token = result.accessToken
        jellyfinUserId = result.userId
        serverURL = url
        serverName = result.serverName

        let machineID = result.serverID.isEmpty ? url : result.serverID
        let ref = ServerRef(machineIdentifier: machineID, name: result.serverName,
                            baseURL: url, owned: true, token: result.accessToken, userId: result.userId)
        availableServers = [ref]

        isAuthInProgress = false
        currentAuthAttempt = nil
        justAuthenticated = true
        lastFailureDiagnostic = nil
        Analytics.track(.connectCompleted(backend: .emby, serverCount: 1))

        setSelectedServers([ref])
        saveCredentials()
        await presentLibrarySelectionOrScan()
    }

    /// Cleans up a typed Jellyfin / Emby address (see `ServerURLNormalizer`). Only used to
    /// check that something usable was typed; sign-in itself tries every candidate.
    static func normalizeJellyfinServerURL(_ raw: String) -> String {
        ServerURLNormalizer.normalize(raw)
    }

    /// Runs a sign-in call against each candidate base URL in order and returns the one
    /// that answered. A bare IP tries `:8096` first and the address as typed second.
    /// Moves on only when the first try clearly hit the wrong place (nothing listening,
    /// a 404, or a web page); a wrong password or a timeout is a real answer and stops.
    static func tryServerCandidates<T>(_ raw: String, _ operation: (String) async throws -> T) async throws -> (url: String, value: T) {
        let candidates = ServerURLNormalizer.candidates(raw)
        guard !candidates.isEmpty else { throw PlexAPIService.APIError.invalidResponse }
        for (index, url) in candidates.enumerated() {
            do {
                return (url, try await operation(url))
            } catch {
                guard index < candidates.count - 1, isWrongPlaceError(error) else { throw error }
            }
        }
        throw PlexAPIService.APIError.invalidResponse
    }

    /// Quick Connect failing to start was one message for two different problems, and the
    /// common one (the server wasn't reachable at that address) got the wrong advice.
    /// Jellyfin answers 401 when Quick Connect is switched off.
    static func quickConnectFailureMessage(_ error: Error) -> String {
        if error is URLError { return serverUnreachableMessage(error, backend: "Jellyfin") }
        switch error as? PlexAPIService.APIError {
        case .unauthorized?:
            return "Quick Connect is off on this server. Turn it on in Jellyfin (Dashboard, then General), or sign in with your password."
        case .httpFailure(statusCode: 404)?, .receivedMarkupInsteadOfJSON?:
            return "That address answered, but it isn't Jellyfin. Check the address and port (Jellyfin uses 8096)."
        default:
            return "Could not start Quick Connect. Check the server address, or sign in with your password."
        }
    }

    static func isWrongPlaceError(_ error: Error) -> Bool {
        if let urlError = error as? URLError { return urlError.code == .cannotConnectToHost }
        switch error as? PlexAPIService.APIError {
        case .httpFailure(statusCode: 404)?, .receivedMarkupInsteadOfJSON?: return true
        default: return false
        }
    }
}
