//
//  ProfileManager.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 15/11/2025.
//

@preconcurrency import Foundation
import Observation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

@Observable
class ProfileManager {
    private func db() -> Firestore {
        return Firestore.firestore()
    }
    
    var userProfile: UserProfile?
    private(set) var didCreateDefaultProfile = false
    @ObservationIgnored private var profileListener: ListenerRegistration?

    func stopProfileListener() {
        profileListener?.remove()
        profileListener = nil
    }

    private func listenToProfile(userId: String) {
        stopProfileListener()
        profileListener = db().collection("users").document(userId)
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                guard let self else { return }
                if let error {
                    FirebaseOperationDiagnostics.log(error, service: "Firestore", operation: "listenProfile", resourceTemplate: "users/{uid}")
                    Task { @MainActor in
                        guard Auth.auth().currentUser?.uid == userId else { return }
                        self.userProfile = self.userProfile?.clearingLocalHealthData()
                    }
                    return
                }
                if let snapshot, snapshot.metadata.isFromCache {
                    Task { @MainActor in
                        guard Auth.auth().currentUser?.uid == userId else { return }
                        self.userProfile = self.userProfile?.clearingLocalHealthData()
                    }
                    return
                }
                guard let snapshot, !snapshot.metadata.hasPendingWrites,
                      let profile = try? snapshot.data(as: UserProfile.self) else { return }
                Task { @MainActor in
                    guard Auth.auth().currentUser?.uid == userId else { return }
                    self.userProfile = profile
                }
            }
    }

    func confirmAccountAge() async throws {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw NSError(domain: "ProfileError", code: 403)
        }
        let document = db().collection("users").document(uid)
        try await document.updateData([
            "accountAgeConfirmedAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp()
        ])
    }

    func setHealthConsent(grant: Bool, confirmed: Bool = false) async throws {
        guard let uid = Auth.auth().currentUser?.uid else {
            throw NSError(domain: "ProfileError", code: 403)
        }
        let callable = Functions.functions(region: "europe-west1").httpsCallable("setHealthConsent")
        _ = try await callable.call([
            "grant": grant,
            "explicitConsent": confirmed,
            "minimumAgeConfirmed": confirmed,
            "policyVersion": LegalLinks.privacyPolicyVersion
        ])
        // A server read confirms the new state before presenting success.
        let snapshot = try await db().collection("users").document(uid).getDocument(source: .server)
        let profile = try snapshot.data(as: UserProfile.self)
        guard grant ? profile.hasCurrentHealthConsent : (!profile.hasCurrentHealthConsent && profile.healthCleanupPending != true) else {
            throw NSError(domain: "ProfileError", code: 409)
        }
        await MainActor.run { self.userProfile = profile }
    }

// MARK:  --- UTWORZENIE DOMYŚLNEGO PROFILU ---
    private func createDefaultProfile(userId: String) -> UserProfile {
        var profile = UserProfile.empty(userId: userId)
        profile.firstName = ""
        profile.lastName = ""
        profile.dateOfBirth = .distantPast
        profile.weight = 0
        profile.height = 0
        return profile
    }

    /// Create an account profile without collecting health information.
    func createBasicProfile(uid: String, firstName: String, lastName: String, imageURL: String?, ageConfirmed: Bool = false) async throws {
        guard Auth.auth().currentUser?.uid == uid else {
            throw NSError(domain: "ProfileError", code: 403)
        }
        let document = db().collection("users").document(uid)
        var fields: [String: Any] = [
            "uid": uid, "firstName": firstName, "lastName": lastName,
            "createdAt": FieldValue.serverTimestamp(), "updatedAt": FieldValue.serverTimestamp()
        ]
        if let imageURL { fields["profileImageURL"] = imageURL }
        if ageConfirmed { fields["accountAgeConfirmedAt"] = FieldValue.serverTimestamp() }
        try await document.setData(fields)
        let snapshot = try await document.getDocument(source: .server)
        let profile = try snapshot.data(as: UserProfile.self)
        await MainActor.run { self.userProfile = profile }
    }

    /// Zapisuje dane profilowe użytkownika do Firestore.
    func saveUserProfile(profile: UserProfile, uid: String, removingProfileImage: Bool = false) async throws {
        guard Auth.auth().currentUser?.uid == uid, profile.userId == uid else {
            throw NSError(domain: "ProfileError", code: 403)
        }
        let normalizedProfile = profile.canonicalizedForStorage()
        let document = db().collection("users").document(uid)
        
        do {
            try await writeProfile(normalizedProfile, to: document, removingProfileImage: removingProfileImage)
            await MainActor.run {
                self.userProfile = normalizedProfile
                self.didCreateDefaultProfile = false
            }
            do {
                try await HydrationTargetHistoryStore.recordCurrentDay(
                    profile: normalizedProfile,
                    userID: uid
                )
            } catch {
                print("ProfileManager: Hydration target history could not be updated: \(error.localizedDescription)")
            }
        } catch {
            FirebaseOperationDiagnostics.log(
                error,
                service: "Firestore",
                operation: "saveProfile",
                resourceTemplate: "users/{uid}"
            )
            throw error
        }
    }
    
    /// Pobiera profil użytkownika z Firestore. Jeśli profil nie istnieje, tworzy domyślny.
    func fetchUserProfile(userId: String) async throws {
        guard Auth.auth().currentUser?.uid == userId else {
            throw NSError(domain: "ProfileError", code: 403)
        }
        await MainActor.run { self.didCreateDefaultProfile = false }
        let docRef = db().collection("users").document(userId)
        let document = try await docRef.getDocument(source: .server)

        if document.exists {
            do {
                let profile = try document.data(as: UserProfile.self)
                await MainActor.run {
                    self.userProfile = profile
                }
                do {
                    try await HydrationTargetHistoryStore.recordCurrentDay(profile: profile, userID: userId)
                } catch {
                    print("ProfileManager: Today's hydration target could not be recorded: \(error.localizedDescription)")
                }
            } catch {
                FirebaseOperationDiagnostics.log(
                    error,
                    service: "Firestore",
                    operation: "decodeProfile",
                    resourceTemplate: "users/{uid}"
                )
                throw NSError(domain: "ProfileError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Profile data mapping error. Verify that the UserProfile model matches the Firestore data."])
            }
        } else {
            let defaultProfile = createDefaultProfile(userId: userId)
            do {
                try await createBasicProfile(uid: userId, firstName: "", lastName: "", imageURL: nil)
            } catch {
                print("ProfileManager: Default profile creation failed.")
                throw error
            }

            await MainActor.run {
                self.userProfile = defaultProfile
                self.didCreateDefaultProfile = true
            }
            do {
                try await HydrationTargetHistoryStore.recordCurrentDay(profile: defaultProfile, userID: userId)
            } catch {
                print("ProfileManager: Today's unavailable hydration target could not be recorded: \(error.localizedDescription)")
            }
        }
        listenToProfile(userId: userId)
    }
    
    func clearLocalData() {
        stopProfileListener()
        userProfile = nil
        didCreateDefaultProfile = false
    }

    private func writeProfile(
        _ profile: UserProfile,
        to document: DocumentReference,
        removingProfileImage: Bool
    ) async throws {
        var fields = try Firestore.Encoder().encode(profile)
        fields["uid"] = profile.userId
        fields["updatedAt"] = FieldValue.serverTimestamp()

        let snapshot = try await document.getDocument()
        if snapshot.exists {
            // Consent changes are server-only. Ordinary profile edits cannot
            // restore a withdrawn consent or overwrite its revision.
            for key in ["healthDataConsentAt", "ageEligibilityConfirmedAt", "privacyPolicyVersion",
                        "healthConsentRevision", "healthConsentWithdrawnAt", "healthCleanupPending"] {
                fields.removeValue(forKey: key)
            }
            if !profile.hasCurrentHealthConsent {
                let allowed = Set(["uid", "firstName", "lastName", "profileImageURL", "updatedAt"])
                fields = fields.filter { allowed.contains($0.key) }
            } else if let revision = profile.healthConsentRevision {
                fields["profileWriteRevision"] = revision
            }
            fields.removeValue(forKey: "createdAt")
            if snapshot.data()?["createdAt"] == nil {
                fields["createdAt"] = FieldValue.serverTimestamp()
            }
            if profile.hasCurrentHealthConsent && profile.referenceWeightKg == nil { fields["referenceWeightKg"] = FieldValue.delete() }
            if profile.hasCurrentHealthConsent && profile.weightGoal == nil { fields["weightGoal"] = FieldValue.delete() }
            if profile.profileImageURL == nil || removingProfileImage {
                fields["profileImageURL"] = FieldValue.delete()
            }
            try await document.updateData(fields)
        } else {
            fields["createdAt"] = FieldValue.serverTimestamp()
            if profile.ageEligibilityConfirmedAt != nil {
                fields["accountAgeConfirmedAt"] = FieldValue.serverTimestamp()
            }
            try await document.setData(fields)
        }
    }
}
