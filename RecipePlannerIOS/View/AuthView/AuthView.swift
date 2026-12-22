import SwiftUI
import FirebaseAuth
import Observation

struct AuthView: View {
    @Environment(AuthManager.self) private var authManager
    @Environment(ProfileManager.self) private var profileManager
    @Environment(StorageManager.self) private var storageManager
    @Environment(RecipeManager.self) private var recipeManager
    @Environment(NotificationManager.self) private var notificationManager

    @State private var waterManager: WaterManager?
    @State private var mealPlanManager: MealPlannerManager?
    @State private var shoppingListManager = ShoppingListManager()
    @State private var userSettingsSyncManager = UserSettingsSyncManager()
    @State private var loadedUserID: String?
    @State private var loadingUserID: String?
    @State private var showProfileReview = false
    @State private var showingDeleteAccountAlert = false
    @State private var deletePassword = ""
    @State private var deletionInProgress = false
    @State private var flowError: LocalizedStringKey?
    @State private var showFlowError = false
    @State private var confirmsAccountAge = false
    @State private var confirmingAccountAge = false

    var body: some View {
        Group {
            if authManager.isAuthenticated {
                authenticatedContent
            } else {
                LoginView()
                    .environment(authManager)
                    .environment(profileManager)
            }
        }
        .onChange(of: profileManager.userProfile?.hasCurrentHealthConsent) { _, consent in
            let enabled = consent == true
            waterManager?.setHealthProcessingEnabled(enabled)
            if !enabled {
                UserDefaults.standard.set(false, forKey: "waterReminderEnabled")
                notificationManager.cancelAllWaterReminders()
            }
        }
        .onChange(of: authManager.user?.uid) { _, userID in
            if let userID {
                loadAccountData(for: userID)
            } else {
                clearSignedOutState()
            }
        }
        .onChange(of: authManager.isAuthenticated) { _, isAuthenticated in
            if !isAuthenticated {
                clearSignedOutState()
            } else if let userID = authManager.user?.uid {
                loadAccountData(for: userID)
            }
        }
        .onChange(of: authManager.isCompletingRegistration) { _, isCompleting in
            if !isCompleting, let userID = authManager.user?.uid {
                loadAccountData(for: userID)
            }
        }
        .onAppear {
            authManager.setupAuthStateListener()
            if let userID = Auth.auth().currentUser?.uid {
                loadAccountData(for: userID)
            }
        }
        .sheet(isPresented: $showProfileReview) {
            if let profile = profileManager.userProfile, let waterManager {
                ProfileEditView(profile: profile)
                    .environment(authManager)
                    .environment(profileManager)
                    .environment(storageManager)
                    .environment(waterManager)
            }
        }
        .alert(AppLocalization.key("Delete account permanently?"), isPresented: $showingDeleteAccountAlert) {
            if requiresPasswordForDeletion {
                SecureField(AppLocalization.key("Current password"), text: $deletePassword)
            }
            Button(AppLocalization.key("Delete Permanently"), role: .destructive) {
                Task { await deleteAccount() }
            }
            Button(AppLocalization.key("Cancel"), role: .cancel) { deletePassword = "" }
        } message: {
            Text(AppLocalization.key("Your account and associated data will be permanently removed. If sign-in cannot be verified, deletion will not start."))
        }
        .alert(AppLocalization.key("Account action failed"), isPresented: $showFlowError) {
            Button(AppLocalization.key("OK"), role: .cancel) { flowError = nil }
        } message: {
            Text(flowError ?? AppLocalization.key("An unknown error occurred."))
        }
    }

    @ViewBuilder
    private var authenticatedContent: some View {
        if let userID = authManager.user?.uid,
           loadedUserID == userID,
           let waterManager,
           let mealPlanManager,
           let profile = profileManager.userProfile {
            if !profile.hasAccountAgeConfirmation {
                VStack(spacing: 20) {
                    Toggle(AppLocalization.key("I confirm that I am at least 16 years old."), isOn: $confirmsAccountAge)
                    Button(AppLocalization.key("Continue")) {
                        Task {
                            confirmingAccountAge = true
                            defer { confirmingAccountAge = false }
                            do {
                                try await profileManager.confirmAccountAge()
                            } catch {
                                flowError = AppLocalization.key("An unknown error occurred.")
                                showFlowError = true
                            }
                        }
                    }
                    .disabled(!confirmsAccountAge || confirmingAccountAge)
                    Button(AppLocalization.key("Sign out"), action: signOut)
                    Button(AppLocalization.key("Delete account")) { showingDeleteAccountAlert = true }
                }
                .padding()
            } else {
                AppTabView()
                    .environment(authManager)
                    .environment(profileManager)
                    .environment(storageManager)
                    .environment(recipeManager)
                    .environment(waterManager)
                    .environment(mealPlanManager)
                    .environment(shoppingListManager)
                    .environment(userSettingsSyncManager)
                    .sheet(isPresented: $showProfileReview) {
                        ProfileEditView(profile: profile)
                            .environment(authManager)
                            .environment(profileManager)
                            .environment(storageManager)
                            .environment(waterManager)
                    }
            }
        } else {
            CustomLoadingView(imageName: "launchScreen")
                .environment(authManager)
                .environment(profileManager)
                .environment(storageManager)
                .environment(recipeManager)
                .environment(shoppingListManager)
        }
    }

    private var isGoogleAccount: Bool {
        authManager.user?.providerData.contains { $0.providerID == AuthProviderID.google.rawValue } == true
    }

    private var requiresPasswordForDeletion: Bool {
        authManager.usesPasswordProvider
    }

    private func loadAccountData(for userID: String) {
        guard !authManager.isCompletingRegistration,
              loadedUserID != userID,
              loadingUserID != userID else { return }
        loadingUserID = userID
        shoppingListManager.load(forUserID: userID)

        if let previousUserID = loadedUserID, previousUserID != userID {
            waterManager?.clearLocalData()
            mealPlanManager?.clearLocalData()
            waterManager = nil
            mealPlanManager = nil
            profileManager.clearLocalData()
            recipeManager.clearLocalData()
            loadedUserID = nil
        }

        Task {
            do {
                await userSettingsSyncManager.load(forUserID: userID)
                let newMealPlanManager = MealPlannerManager(userId: userID)
                try await profileManager.fetchUserProfile(userId: userID)
                let newWaterManager = WaterManager(
                    userId: userID,
                    healthProcessingEnabled: profileManager.userProfile?.hasCurrentHealthConsent == true
                )
                guard profileManager.userProfile != nil else {
                    throw NSError(domain: "AuthViewError", code: 1)
                }
                try await recipeManager.fetchUserRecipes(userId: userID)
                waterManager = newWaterManager
                mealPlanManager = newMealPlanManager
                loadedUserID = userID
                loadingUserID = nil
            } catch {
                FirebaseOperationDiagnostics.log(
                    error,
                    service: "Firestore",
                    operation: "loadAuthenticatedAccount",
                    resourceTemplate: "users/{uid}, recipes/{recipeID}"
                )
                loadingUserID = nil
                flowError = AppLocalization.key("We couldn't load your account data. Please check your connection and try again.")
                showFlowError = true
            }
        }
    }

    private func signOut() {
        do {
            try authManager.signOut()
        } catch {
            flowError = AppLocalization.key("We couldn't sign you out. Please try again.")
            showFlowError = true
        }
    }

    private func deleteAccount() async {
        guard !deletionInProgress,
              let waterManager,
              let mealPlanManager else { return }
        deletionInProgress = true
        defer { deletionInProgress = false }

        do {
            try await authManager.deleteUserAndData(
                password: deletePassword.isEmpty ? nil : deletePassword,
                profileManager: profileManager,
                recipeManager: recipeManager,
                storageManager: storageManager,
                waterManager: waterManager,
                mealPlannerManager: mealPlanManager,
                shoppingListManager: shoppingListManager,
                notificationManager: notificationManager
            )
            deletePassword = ""
        } catch let error as AccountDeletionError {
            switch error {
            case .reauthenticationFailed:
                flowError = AppLocalization.key("We couldn't verify your sign-in. No account data was deleted.")
            case .dataCleanupFailed:
                flowError = AppLocalization.key("Some account data could not be removed. Your sign-in account remains active; some data may already have been removed. Retry or contact support.")
            case .authenticationDeletionFailed:
                flowError = AppLocalization.key("Your personal data was removed, but the sign-in account could not be deleted. Please contact support.")
            case .missingUser, .unsupportedSignInProvider:
                flowError = AppLocalization.key("We couldn't verify your account. Please sign in again or contact support.")
            }
            showFlowError = true
        } catch {
            flowError = AppLocalization.key("Account deletion failed. Please try again or contact support.")
            showFlowError = true
        }
    }

    private func clearSignedOutState() {
        notificationManager.cancelAllWaterReminders()
        waterManager?.clearLocalData()
        mealPlanManager?.clearLocalData()
        waterManager = nil
        mealPlanManager = nil
        loadedUserID = nil
        loadingUserID = nil
        profileManager.clearLocalData()
        recipeManager.clearLocalData()
        shoppingListManager.clearLocalData()
        userSettingsSyncManager.stop()
    }
}
