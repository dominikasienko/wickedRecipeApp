//
//  AuthManager.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 15/11/2025.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import Observation

enum AccountDeletionError: Error {
    case missingUser
    case unsupportedSignInProvider
    case reauthenticationFailed
    case dataCleanupFailed
    case authenticationDeletionFailed
}

enum FirebaseOperationDiagnostics {
    static func log(
        _ error: Error,
        service: String,
        operation: String,
        resourceTemplate: String
    ) {
        let failure = error as NSError
        let authenticated = Auth.auth().currentUser != nil
        print(
            "Firebase diagnostic: service=\(service), operation=\(operation), "
                + "resource=\(resourceTemplate), authenticated=\(authenticated), "
                + "domain=\(failure.domain), code=\(failure.code)"
        )
    }
}

enum FirebaseAuthFailurePresentation {
    static func messageKey(for error: Error) -> String {
        let failure = error as NSError
        guard failure.domain == AuthErrorDomain,
              let code = AuthErrorCode(rawValue: failure.code) else {
            return "The sign-in service returned an error. Please try again."
        }

        switch code {
        case .invalidEmail:
            return "Enter a valid email address."
        case .invalidCredential, .wrongPassword, .userNotFound:
            // Keep the message non-enumerating for accounts protected by email privacy.
            return "The email or password is incorrect."
        case .networkError:
            return "We couldn't connect to the sign-in service. Check your connection and retry."
        case .tooManyRequests:
            return "Too many attempts. Please wait and try again."
        case .userDisabled:
            return "This account is disabled. Contact support."
        case .operationNotAllowed:
            return "This sign-in method is not enabled. Contact support."
        case .invalidAPIKey, .appNotAuthorized, .customTokenMismatch, .invalidCustomToken:
            return "The authentication service is not configured correctly. Contact support."
        default:
            return "The sign-in service returned an error. Please try again."
        }
    }

    static func log(_ error: Error, operation: String) {
        // Deliberately omit localizedDescription, credentials, account identifiers, and tokens.
        FirebaseOperationDiagnostics.log(
            error,
            service: "Authentication",
            operation: operation,
            resourceTemplate: "Firebase Auth session"
        )
    }
}

@Observable
class AuthManager {
    var isAuthenticated: Bool = false
    var isCompletingRegistration = false
    var user: User?

    var usesPasswordProvider: Bool {
        user?.providerData.contains { $0.providerID == "password" } == true
    }
    
    private var authHandle: AuthStateDidChangeListenerHandle?
    private var googleOAuthProvider: OAuthProvider?

    init() {
        print("AuthManager: Instance initialized. Awaiting Firebase configuration...")
    }

    func setupAuthStateListener() {
        if authHandle != nil { return }
        
        // Bezpieczne wywołanie Auth.auth() po konfiguracji FirebaseApp
        self.authHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            DispatchQueue.main.async {
                self?.user = user
                self?.isAuthenticated = user != nil
                print("Auth status changed.")
            }
        }
    }
    
// MARK: --- METODY AUTH ---

    // Metoda rejestracji zwracająca UID
    func register(email: String, password: String) async throws -> String {
        isCompletingRegistration = true
        do {
            let result = try await Auth.auth().createUser(withEmail: email, password: password)
            return result.user.uid
        } catch {
            isCompletingRegistration = false
            throw error
        }
    }

    func finishRegistration() {
        isCompletingRegistration = false
    }

    func signIn(email: String, password: String) async throws {
        _ = try await Auth.auth().signIn(withEmail: email, password: password)
    }
    
    func signInWithGoogle() async throws {
        let provider = OAuthProvider(providerID: AuthProviderID.google.rawValue)
        provider.scopes = ["email", "profile"]
        
        googleOAuthProvider = provider
        defer { googleOAuthProvider = nil }
        
        _ = try await Auth.auth().signIn(with: provider, uiDelegate: nil)
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }
    
    func sendPasswordReset(withEmail email: String) async throws {
            try await Auth.auth().sendPasswordReset(withEmail: email)
        }

    func deleteUserAndData(
        password: String?,
        profileManager: ProfileManager,
        recipeManager: RecipeManager,
        storageManager: StorageManager,
        waterManager: WaterManager,
        mealPlannerManager: MealPlannerManager,
        shoppingListManager: ShoppingListManager,
        notificationManager: NotificationManager
    ) async throws {
        guard let currentUser = Auth.auth().currentUser,
              currentUser.uid == user?.uid else {
            throw AccountDeletionError.missingUser
        }

        do {
            try await reauthenticate(password: password)
        } catch {
            throw AccountDeletionError.reauthenticationFailed
        }

        do {
            let deletion = Functions.functions(region: "europe-west1")
                .httpsCallable("deleteMyAccount")
            _ = try await deletion.call()
        } catch {
            throw AccountDeletionError.dataCleanupFailed
        }

        await clearLocalAccountData(
            profileManager: profileManager,
            recipeManager: recipeManager,
            waterManager: waterManager,
            mealPlannerManager: mealPlannerManager,
            shoppingListManager: shoppingListManager,
            notificationManager: notificationManager
        )

        await MainActor.run {
            self.user = nil
            self.isAuthenticated = false
        }
    }

    private func clearLocalAccountData(
        profileManager: ProfileManager,
        recipeManager: RecipeManager,
        waterManager: WaterManager,
        mealPlannerManager: MealPlannerManager,
        shoppingListManager: ShoppingListManager,
        notificationManager: NotificationManager
    ) async {
        await MainActor.run {
            waterManager.clearLocalData()
            mealPlannerManager.clearLocalData()
            recipeManager.clearLocalData()
            profileManager.clearLocalData()
            shoppingListManager.clearLocalData()
            AppPreferenceStore.resetAfterAccountDeletion()
            if let bundleIdentifier = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bundleIdentifier)
            }
            notificationManager.cancelAllWaterReminders()
        }
    }

    func reauthenticate(password: String?) async throws {
        guard let user = Auth.auth().currentUser,
              user.uid == self.user?.uid else {
            throw AccountDeletionError.missingUser
        }
        let providers = Set(user.providerData.map(\.providerID))

        if providers.contains("password") {
            guard let email = user.email, let password, !password.isEmpty else {
                throw AccountDeletionError.reauthenticationFailed
            }
            let credential = EmailAuthProvider.credential(withEmail: email, password: password)
            try await user.reauthenticate(with: credential)
            return
        }

        if providers.contains(AuthProviderID.google.rawValue) {
            let provider = OAuthProvider(providerID: AuthProviderID.google.rawValue)
            provider.scopes = ["email", "profile"]
            try await user.reauthenticate(with: provider, uiDelegate: nil)
            return
        }

        throw AccountDeletionError.unsupportedSignInProvider
    }
}
