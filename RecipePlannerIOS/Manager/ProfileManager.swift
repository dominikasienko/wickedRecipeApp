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

@Observable
class ProfileManager {
    private func db() -> Firestore {
        return Firestore.firestore()
    }
    
    var userProfile: UserProfile?
    private(set) var didCreateDefaultProfile = false

// MARK:  --- UTWORZENIE DOMYŚLNEGO PROFILU ---
    private func createDefaultProfile(userId: String) -> UserProfile {
        return UserProfile(
            id: nil,
            userId: userId,
            firstName: "",
            lastName: "",
            dateOfBirth: Date(),
            weight: 70.0,
            height: 170.0,
            gender: "other",
            activityLevel: "",
            selectedDiets: [],
            weightGoal: nil,
            profileImageURL: nil,
            canUseGeneralEstimates: false
        )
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
        let document = try await docRef.getDocument()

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
                try await writeProfile(defaultProfile, to: docRef, removingProfileImage: false)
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
    }
    
    func clearLocalData() {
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
            fields.removeValue(forKey: "createdAt")
            if snapshot.data()?["createdAt"] == nil {
                fields["createdAt"] = FieldValue.serverTimestamp()
            }
            if profile.referenceWeightKg == nil { fields["referenceWeightKg"] = FieldValue.delete() }
            if profile.weightGoal == nil { fields["weightGoal"] = FieldValue.delete() }
            if profile.profileImageURL == nil || removingProfileImage {
                fields["profileImageURL"] = FieldValue.delete()
            }
            if profile.canUseGeneralEstimates == nil { fields["canUseGeneralEstimates"] = FieldValue.delete() }
            if profile.ageEligibilityConfirmedAt == nil { fields["ageEligibilityConfirmedAt"] = FieldValue.delete() }
            if profile.healthDataConsentAt == nil { fields["healthDataConsentAt"] = FieldValue.delete() }
            if profile.privacyPolicyVersion == nil { fields["privacyPolicyVersion"] = FieldValue.delete() }
            try await document.updateData(fields)
        } else {
            fields["createdAt"] = FieldValue.serverTimestamp()
            try await document.setData(fields)
        }
    }
}
