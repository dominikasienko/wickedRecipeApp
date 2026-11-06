import Foundation
import FirebaseAuth
import FirebaseFirestore
import Observation

@MainActor
@Observable
final class UserSettingsSyncManager {
    private static let migrationKey = "UserPreferencesCloudMigrationComplete"
    private static let scopedPrefix = "UserPreferences."
    private static let pendingPrefix = "UserPreferencesPending."
    private static let deletedPreferenceMarker = "__WICKED_PREFERENCE_DELETE__"
    private static let preferenceKeys = [
        "waterReminderEnabled", "waterReminderIntervalHours", "waterReminderQuietHoursEnabled",
        "waterReminderQuietStartHour", "waterReminderQuietEndHour", "weightUnitPreference",
        "heightUnitPreference", "volumeUnitPreference", "energyUnitPreference",
        "clockFormatPreference", "weekStartDay", "defaultMealType",
        "hydrationDefaultDrinkTypeRaw", "hydrationDefaultVolumeMl", "hydrationPreferredMilkRaw",
        "hydrationFavoriteDrinkIDs", "selectedWickedCharacter", "highContrastMode",
        "reduceMotionEnabled", "hapticsEnabled", "appLanguagePreference"
    ]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let database = Firestore.firestore()
    @ObservationIgnored private var activeUserID: String?
    @ObservationIgnored private var listener: ListenerRegistration?
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var lastSyncedPreferences: [String: Any] = [:]
    @ObservationIgnored private var pendingPreferences: [String: Any]?
    @ObservationIgnored private var isApplyingRemote = false

    private(set) var hasSyncError = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(forUserID userID: String) async {
        guard !userID.isEmpty, Auth.auth().currentUser?.uid == userID else { return }
        guard activeUserID != userID else { return }

        if let previousUserID = activeUserID {
            persistLocalSnapshot(currentPreferences(), for: previousUserID)
        }
        stopObservation(clearActiveUser: true)
        activeUserID = userID

        if let localPreferences = defaults.dictionary(forKey: Self.scopedPrefix + userID) {
            applyPreferences(localPreferences)
        } else if !defaults.bool(forKey: Self.migrationKey) {
            // Migrate pre-account-scoped settings to the first account only.
            persistLocalSnapshot(currentPreferences(), for: userID)
            defaults.set(true, forKey: Self.migrationKey)
        } else {
            resetCurrentPreferences()
            persistLocalSnapshot(currentPreferences(), for: userID)
        }
        if let pending = defaults.dictionary(forKey: Self.pendingPrefix + userID) {
            applyPreferences(applying(pending, to: currentPreferences()))
            pendingPreferences = filtered(pending)
        }

        do {
            let reference = settingsDocument(for: userID)
            let document = try await reference.getDocument(source: .server)
            guard activeUserID == userID, Auth.auth().currentUser?.uid == userID else { return }

            if document.exists, let preferences = document.data()?["preferences"] as? [String: Any] {
                let remote = filtered(preferences)
                var merged = defaults.dictionary(forKey: Self.scopedPrefix + userID) ?? [:]
                merged.merge(remote) { _, serverValue in serverValue }
                let pending = defaults.dictionary(forKey: Self.pendingPrefix + userID) ?? [:]
                merged = applying(pending, to: merged)
                applyPreferences(merged)
                lastSyncedPreferences = remote
                let changesToUpload = combined(
                    differences(from: remote, to: merged),
                    with: filtered(pending)
                )
                if !changesToUpload.isEmpty {
                    scheduleSave(changesToUpload, for: userID)
                }
            } else {
                let initialPreferences = currentPreferences()
                try await write(initialPreferences, for: userID)
                lastSyncedPreferences = initialPreferences
                pendingPreferences = nil
                defaults.removeObject(forKey: Self.pendingPrefix + userID)
            }
            hasSyncError = false
        } catch {
            hasSyncError = true
        }

        guard activeUserID == userID, Auth.auth().currentUser?.uid == userID else { return }
        attachListener(for: userID)
        startObservingDefaults()
    }

    func stop() {
        if let activeUserID {
            persistLocalSnapshot(currentPreferences(), for: activeUserID)
        }
        stopObservation(clearActiveUser: true)
        resetCurrentPreferences()
        hasSyncError = false
    }

    func retry() {
        guard let userID = activeUserID,
              Auth.auth().currentUser?.uid == userID else { return }
        if let pendingPreferences {
            scheduleSave(pendingPreferences, for: userID)
        } else {
            Task { await refreshFromServer(for: userID) }
        }
    }

    private func refreshFromServer(for userID: String) async {
        do {
            let document = try await settingsDocument(for: userID).getDocument(source: .server)
            guard activeUserID == userID, Auth.auth().currentUser?.uid == userID else { return }
            if document.exists, let preferences = document.data()?["preferences"] as? [String: Any] {
                let remote = filtered(preferences)
                var merged = defaults.dictionary(forKey: Self.scopedPrefix + userID) ?? [:]
                merged.merge(remote) { _, serverValue in serverValue }
                let pending = defaults.dictionary(forKey: Self.pendingPrefix + userID) ?? [:]
                merged = applying(pending, to: merged)
                applyPreferences(merged)
                lastSyncedPreferences = remote
                let changesToUpload = combined(
                    differences(from: remote, to: merged),
                    with: filtered(pending)
                )
                if !changesToUpload.isEmpty {
                    scheduleSave(changesToUpload, for: userID)
                }
            } else {
                let preferences = currentPreferences()
                try await write(preferences, for: userID)
                lastSyncedPreferences = preferences
                pendingPreferences = nil
                defaults.removeObject(forKey: Self.pendingPrefix + userID)
            }
            hasSyncError = false
        } catch {
            hasSyncError = true
        }
    }

    private func startObservingDefaults() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleLocalDefaultsChange() }
        }
    }

    private func handleLocalDefaultsChange() {
        guard !isApplyingRemote,
              let userID = activeUserID,
              Auth.auth().currentUser?.uid == userID else { return }
        let preferences = currentPreferences()
        persistLocalSnapshot(preferences, for: userID)
        var changes = pendingPreferences
            ?? defaults.dictionary(forKey: Self.pendingPrefix + userID)
            ?? [:]
        for key in Self.preferenceKeys {
            if Self.equalValue(preferences[key], lastSyncedPreferences[key]) {
                changes.removeValue(forKey: key)
            } else if let value = preferences[key] {
                changes[key] = value
            } else {
                changes[key] = Self.deletedPreferenceMarker
            }
        }
        guard !changes.isEmpty else {
            saveTask?.cancel()
            saveTask = nil
            pendingPreferences = nil
            defaults.removeObject(forKey: Self.pendingPrefix + userID)
            return
        }
        guard !Self.equal(changes, pendingPreferences ?? [:]) else { return }
        scheduleSave(changes, for: userID)
    }

    private func scheduleSave(_ preferences: [String: Any], for userID: String) {
        pendingPreferences = preferences
        defaults.set(filtered(preferences), forKey: Self.pendingPrefix + userID)
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(400))
                guard activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                try await writePatch(preferences, for: userID)
                let confirmed = try await settingsDocument(for: userID).getDocument(source: .server)
                guard !Task.isCancelled,
                      activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                let serverPreferences = filtered(confirmed.data()?["preferences"] as? [String: Any] ?? [:])
                lastSyncedPreferences = serverPreferences
                applyPreferences(serverPreferences)
                pendingPreferences = nil
                self.defaults.removeObject(forKey: Self.pendingPrefix + userID)
                hasSyncError = false
            } catch is CancellationError {
                return
            } catch {
                hasSyncError = true
            }
        }
    }

    private func attachListener(for userID: String) {
        listener = settingsDocument(for: userID).addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Task { @MainActor [weak self] in
                guard let self,
                      self.activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                if error != nil {
                    self.hasSyncError = true
                    return
                }
                guard let snapshot,
                      snapshot.exists,
                      !snapshot.metadata.isFromCache,
                      !snapshot.metadata.hasPendingWrites,
                      let preferences = snapshot.data()?["preferences"] as? [String: Any] else { return }

                let remote = self.filtered(preferences)
                let local = self.currentPreferences()
                if self.pendingPreferences != nil { return }
                let unsavedLocalChanges = self.differences(from: self.lastSyncedPreferences, to: local)
                if !unsavedLocalChanges.isEmpty {
                    self.handleLocalDefaultsChange()
                    return
                }
                if !Self.equal(remote, local) {
                    self.applyPreferences(remote)
                }
                self.lastSyncedPreferences = remote
                self.hasSyncError = false
            }
        }
    }

    private func write(_ preferences: [String: Any], for userID: String) async throws {
        guard Auth.auth().currentUser?.uid == userID,
              activeUserID == userID else {
            throw NSError(domain: "UserSettingsSyncError", code: 403)
        }
        try await settingsDocument(for: userID).setData([
            "userId": userID,
            "preferences": filtered(preferences),
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    private func writePatch(_ patch: [String: Any], for userID: String) async throws {
        guard Auth.auth().currentUser?.uid == userID,
              activeUserID == userID else {
            throw NSError(domain: "UserSettingsSyncError", code: 403)
        }
        var fields: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
        for (key, value) in filtered(patch) {
            fields["preferences.\(key)"] = (value as? String) == Self.deletedPreferenceMarker
                ? FieldValue.delete()
                : value
        }
        try await settingsDocument(for: userID).updateData(fields)
    }

    private func settingsDocument(for userID: String) -> DocumentReference {
        database.collection("users").document(userID)
            .collection("settings").document("preferences")
    }

    private func currentPreferences() -> [String: Any] {
        let values = defaults.dictionaryRepresentation()
        return Self.preferenceKeys.reduce(into: [:]) { result, key in
            if let value = values[key] { result[key] = value }
        }
    }

    private func filtered(_ preferences: [String: Any]) -> [String: Any] {
        preferences.filter { Self.preferenceKeys.contains($0.key) }
    }

    private func applying(_ patch: [String: Any], to base: [String: Any]) -> [String: Any] {
        var result = filtered(base)
        for (key, value) in filtered(patch) {
            if (value as? String) == Self.deletedPreferenceMarker {
                result.removeValue(forKey: key)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private func differences(from baseline: [String: Any], to values: [String: Any]) -> [String: Any] {
        Self.preferenceKeys.reduce(into: [:]) { result, key in
            if !Self.equalValue(baseline[key], values[key]) {
                result[key] = values[key] ?? Self.deletedPreferenceMarker
            }
        }
    }

    private func combined(_ first: [String: Any], with second: [String: Any]) -> [String: Any] {
        var result = first
        result.merge(second) { _, latest in latest }
        return result
    }

    private func applyPreferences(_ preferences: [String: Any]) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        for key in Self.preferenceKeys {
            if let value = preferences[key] {
                defaults.set(value, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        if let userID = activeUserID {
            persistLocalSnapshot(currentPreferences(), for: userID)
        }
    }

    private func resetCurrentPreferences() {
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        Self.preferenceKeys.forEach(defaults.removeObject(forKey:))
    }

    private func persistLocalSnapshot(_ preferences: [String: Any], for userID: String) {
        defaults.set(filtered(preferences), forKey: Self.scopedPrefix + userID)
    }

    private func stopObservation(clearActiveUser: Bool) {
        listener?.remove()
        listener = nil
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        saveTask?.cancel()
        saveTask = nil
        pendingPreferences = nil
        if clearActiveUser {
            activeUserID = nil
            lastSyncedPreferences = [:]
        }
    }

    private static func equal(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        NSDictionary(dictionary: lhs).isEqual(to: rhs)
    }

    private static func equalValue(_ lhs: Any?, _ rhs: Any?) -> Bool {
        if lhs == nil && rhs == nil { return true }
        guard let lhs, let rhs else { return false }
        return NSDictionary(dictionary: ["value": lhs]).isEqual(to: ["value": rhs])
    }
}
