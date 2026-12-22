//
//  RecipePlannerIOSTests.swift
//  RecipePlannerIOSTests
//
//  Created by Dominika Sieńko on 26/12/2025.
//

import XCTest
import UIKit
import FirebaseAuth
import FirebaseFirestore
@testable import RecipePlannerIOS

final class RecipePlannerIOSTests: XCTestCase {

    func testAppLanguageResolvesFoundationStringsFromSelectedCatalog() {
        let expected = [
            "en": "Home", "de": "Startseite", "es": "Inicio",
            "fr": "Accueil", "it": "Pagina iniziale", "pl": "Strona główna"
        ]
        for (language, title) in expected {
            XCTAssertEqual(
                AppLocalization.resolved("Home", locale: Locale(identifier: language)),
                title,
                "Unexpected Home translation for \(language)"
            )
        }
    }

    func testFirebaseAuthFailurePresentationSeparatesCredentialsFromServiceFailures() {
        let wrongPassword = NSError(
            domain: AuthErrorDomain,
            code: AuthErrorCode.wrongPassword.rawValue
        )
        XCTAssertEqual(
            FirebaseAuthFailurePresentation.messageKey(for: wrongPassword),
            "The email or password is incorrect."
        )

        let networkFailure = NSError(
            domain: AuthErrorDomain,
            code: AuthErrorCode.networkError.rawValue
        )
        XCTAssertEqual(
            FirebaseAuthFailurePresentation.messageKey(for: networkFailure),
            "We couldn't connect to the sign-in service. Check your connection and retry."
        )

        let providerDisabled = NSError(
            domain: AuthErrorDomain,
            code: AuthErrorCode.operationNotAllowed.rawValue
        )
        XCTAssertEqual(
            FirebaseAuthFailurePresentation.messageKey(for: providerDisabled),
            "This sign-in method is not enabled. Contact support."
        )

        let unrelatedFailure = NSError(domain: "FirestoreErrorDomain", code: 7)
        XCTAssertEqual(
            FirebaseAuthFailurePresentation.messageKey(for: unrelatedFailure),
            "The sign-in service returned an error. Please try again."
        )
    }

    @MainActor
    func testDownsampledImageRespectsDisplayPixelLimit() async throws {
        let size = CGSize(width: 2_400, height: 1_200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let fullSizeImage = renderer.image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let sourceData = try XCTUnwrap(fullSizeImage.jpegData(compressionQuality: 0.9))

        let thumbnail = try await UserImageProcessor.downsampledImage(
            from: sourceData,
            maxPixelDimension: 768
        )
        let cgImage = try XCTUnwrap(thumbnail.cgImage)
        XCTAssertEqual(cgImage.width, 768)
        XCTAssertEqual(cgImage.height, 384)
    }

    // MARK: - UserProfile Tests
    
    /// Tests the age calculation logic based on the birth date.
    func testUserProfileAgeCalculation() {
        // Given: A user born 25 years ago
        let calendar = Calendar.current
        let birthDate = calendar.date(byAdding: .year, value: -25, to: Date())!
        let profile = UserProfile(
            userId: "test_user",
            firstName: "John",
            lastName: "Doe",
            dateOfBirth: birthDate,
            weight: 80.0,
            height: 180.0,
            gender: "Man",
            activityLevel: "Moderate activity",
            selectedDiets: []
        )
        
        // Then: The age should be exactly 25
        XCTAssertEqual(profile.age, 25, "Age calculation should return the correct number of years.")
    }

    func testNASEMAdultEnergyEquationsForAllSexAndActivityCategories() throws {
        let maleExpected: [(String, Double)] = [
            ("inactive", 2552.67),
            ("lowActive", 2754.87),
            ("active", 2934.62),
            ("veryActive", 3226.67)
        ]
        let femaleExpected: [(String, Double)] = [
            ("inactive", 2079.55),
            ("lowActive", 2243.57),
            ("active", 2381.15),
            ("veryActive", 2614.48)
        ]

        for (activity, expected) in maleExpected {
            let profile = makeProfile(age: 30, sex: "man", activity: activity, weight: 70, height: 175)
            XCTAssertEqual(try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal()), expected, accuracy: 0.01)
        }

        for (activity, expected) in femaleExpected {
            let profile = makeProfile(age: 30, sex: "woman", activity: activity, weight: 65, height: 165)
            XCTAssertEqual(try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal()), expected, accuracy: 0.01)
        }
    }

    func testNASEMAdolescentEquationIncludesGrowthAllowance() throws {
        let maleExpected: [(String, Double)] = [
            ("inactive", 2828.62),
            ("lowActive", 3026.10),
            ("active", 3338.39),
            ("veryActive", 3726.13)
        ]
        let femaleExpected: [(String, Double)] = [
            ("inactive", 2220.09),
            ("lowActive", 2430.96),
            ("active", 2603.65),
            ("veryActive", 2886.96)
        ]

        for (activity, expected) in maleExpected {
            let profile = makeProfile(age: 16, sex: "man", activity: activity, weight: 70, height: 175)
            XCTAssertEqual(try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal()), expected, accuracy: 0.01)
        }

        for (activity, expected) in femaleExpected {
            let profile = makeProfile(age: 16, sex: "woman", activity: activity, weight: 65, height: 165)
            XCTAssertEqual(try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal()), expected, accuracy: 0.01)
        }
    }

    func testNASEMAdultEquationBeginsAtAge19AndUpperAgeBoundaryIsEnforced() throws {
        let age19 = makeProfile(age: 19, sex: "man", activity: "inactive", weight: 70, height: 175)
        XCTAssertEqual(try XCTUnwrap(age19.calculateEstimatedEnergyRequirementKcal()), 2671.8, accuracy: 0.01)

        let age100 = makeProfile(age: 100, sex: "woman", activity: "inactive", weight: 65, height: 165)
        XCTAssertNotNil(age100.calculateEstimatedEnergyRequirementKcal())
        XCTAssertEqual(age100.hydrationAssessment()?.efsaReference?.totalWaterMlPerDay, 2_000)

        let age101 = makeProfile(age: 101, sex: "woman", activity: "inactive", weight: 65, height: 165)
        XCTAssertNil(age101.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(age101.hydrationAssessment())
    }

    func testEnergyEstimateRecalculatesFromCurrentProfileValues() throws {
        var profile = makeProfile(age: 30, sex: "man", activity: "lowActive", weight: 70, height: 175)
        let initial = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())

        profile.weight = 80
        let afterWeightChange = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNotEqual(initial, afterWeightChange)

        profile.activityLevel = "active"
        let afterActivityChange = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNotEqual(afterWeightChange, afterActivityChange)
    }

    func testLegacyActivityLabelsMapToUpdatedPALCategories() throws {
        let legacy = makeProfile(age: 30, sex: "man", activity: "Moderate activity", weight: 70, height: 175)
        let canonical = makeProfile(age: 30, sex: "man", activity: "active", weight: 70, height: 175)
        XCTAssertEqual(legacy.calculateEstimatedEnergyRequirementKcal(), canonical.calculateEstimatedEnergyRequirementKcal())
    }

    func testEnergyEstimateDoesNotApplyWeightGoalOrDietMultipliers() throws {
        var baseline = makeProfile(age: 30, sex: "woman", activity: "lowActive", weight: 65, height: 165)
        baseline.weightGoal = "maintain"
        baseline.selectedDiets = ["basic"]

        var weightLossAndVegan = baseline
        weightLossAndVegan.weightGoal = "lose"
        weightLossAndVegan.selectedDiets = ["vegan", "highProtein"]

        XCTAssertEqual(
            try XCTUnwrap(baseline.calculateEstimatedEnergyRequirementKcal()),
            try XCTUnwrap(weightLossAndVegan.calculateEstimatedEnergyRequirementKcal()),
            accuracy: 0.001
        )
    }

    func testGoalTargetsRemainSeparateFromMaintenance() throws {
        var profile = makeProfile(age: 30, sex: "man", activity: "inactive", weight: 85, height: 175)
        let maintenance = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())
        profile.weightGoal = "maintain"
        XCTAssertEqual(try XCTUnwrap(profile.goalEnergyTargetKcal()), maintenance, accuracy: 0.01)
        profile.weightGoal = "lose"
        XCTAssertEqual(try XCTUnwrap(profile.goalEnergyTargetKcal()), maintenance - 600, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(profile.calculateMacrosIfProfileComplete()).totalCalories, Int((maintenance - 600).rounded()))
        profile.weight = 70
        profile.weightGoal = "gain"
        let newMaintenance = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertEqual(try XCTUnwrap(profile.goalEnergyTargetKcal()), newMaintenance + 300, accuracy: 0.01)
        profile.weightGoal = "lose"
        XCTAssertNil(profile.goalEnergyTargetKcal(), "No automatic deficit at normal BMI.")
        profile.weightGoal = "gain"
        profile.dateOfBirth = Calendar.current.date(byAdding: .year, value: -17, to: Date())!
        XCTAssertNil(profile.goalEnergyTargetKcal(), "No adult adjustment for adolescents.")
        profile.weightGoal = nil
        XCTAssertNil(profile.goalEnergyTargetKcal())
    }

    func testDietGuidanceCombinesWithoutChangingMaintenanceOrHydration() throws {
        var profile = makeProfile(age: 30, sex: "woman", activity: "active", weight: 65, height: 165)
        let energy = try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal())
        let water = profile.hydrationAssessment()?.dailyFluidEstimate
        XCTAssertTrue(profile.dietaryGuidance.isEmpty)
        profile.selectedDiets = ["vegan", "vegetarian", "glutenFree", "highProtein", "lowProtein", "highFiber", "easyDigest"]
        XCTAssertEqual(profile.dietaryGuidance, [.vegan, .glutenFree, .conflictingProtein, .fiber, .digestibility])
        XCTAssertEqual(try XCTUnwrap(profile.calculateEstimatedEnergyRequirementKcal()), energy, accuracy: 0.01)
        XCTAssertEqual(profile.hydrationAssessment()?.dailyFluidEstimate, water)
        profile.selectedDiets = ["vegetarian"]
        XCTAssertEqual(profile.dietaryGuidance, [.vegetarian])
        profile.selectedDiets = []
        XCTAssertTrue(profile.dietaryGuidance.isEmpty)
    }

    func testWithdrawnProfileDecodesWithoutHealthFieldsAndCannotCalculate() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "uid": "test", "firstName": "Test", "lastName": "User",
            "healthConsentRevision": 1, "healthConsentWithdrawnAt": 1000.0,
            "healthCleanupPending": false, "privacyPolicyVersion": LegalLinks.privacyPolicyVersion
        ])
        let profile = try JSONDecoder().decode(UserProfile.self, from: data)
        XCTAssertFalse(profile.hasCurrentHealthConsent)
        XCTAssertFalse(profile.isHealthProfileComplete)
        XCTAssertNil(profile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(profile.calculateMacrosIfProfileComplete())
        XCTAssertNil(profile.hydrationAssessment())
    }

    func testUnsupportedOrIneligibleProfilesDoNotReceivePersonalizedTargets() {
        let unsupported = makeProfile(age: 30, sex: "other", activity: "active", weight: 70, height: 175)
        XCTAssertNil(unsupported.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(unsupported.hydrationAssessment()?.efsaReference)

        var notOptedIn = makeProfile(age: 30, sex: "woman", activity: "active", weight: 65, height: 165)
        notOptedIn.canUseGeneralEstimates = false
        XCTAssertNil(notOptedIn.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(notOptedIn.hydrationAssessment())

        notOptedIn.canUseGeneralEstimates = nil
        XCTAssertNil(notOptedIn.calculateEstimatedEnergyRequirementKcal(), "Migrated profiles without an explicit opt-in remain ineligible.")

        let emptyProfile = UserProfile.empty(userId: "new-user")
        XCTAssertNil(emptyProfile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(emptyProfile.hydrationAssessment())
    }

    func testInvalidAgeOrMeasurementsDoNotProduceEnergyEstimate() {
        var profile = makeProfile(age: 30, sex: "man", activity: "active", weight: 70, height: 175)
        profile.weight = .nan
        XCTAssertNil(profile.calculateEstimatedEnergyRequirementKcal())

        profile.weight = 70
        profile.height = .infinity
        XCTAssertNil(profile.calculateEstimatedEnergyRequirementKcal())

        profile.height = 175
        profile.dateOfBirth = Calendar.current.date(byAdding: .year, value: -13, to: Date())!
        XCTAssertNil(profile.calculateEstimatedEnergyRequirementKcal())
    }

    func testAgeEligibilityAndConsentAreRequiredForHealthTargets() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let age16DOB = calendar.date(byAdding: .year, value: -16, to: now)!
        let age15DOB = calendar.date(byAdding: .year, value: -15, to: now)!

        XCTAssertTrue(AgeEligibility.isEligible(dateOfBirth: age16DOB, asOf: now, calendar: calendar))
        XCTAssertFalse(AgeEligibility.isEligible(dateOfBirth: age15DOB, asOf: now, calendar: calendar))

        var profile = makeProfile(age: 30, sex: "woman", activity: "active", weight: 65, height: 165)
        XCTAssertNotNil(profile.calculateEstimatedEnergyRequirementKcal())
        profile.healthDataConsentAt = nil
        XCTAssertNil(profile.calculateEstimatedEnergyRequirementKcal())
        XCTAssertNil(profile.hydrationAssessment())
    }

    func testProfileImageEditStatePreservesReplacesAndRemovesExplicitly() throws {
        var profile = makeProfile(age: 30, sex: "woman", activity: "active", weight: 65, height: 165)
        profile.profileImageURL = "https://storage.example.com/users/test/profile.jpg"

        let unchanged = try XCTUnwrap(ProfileImageEditState.unchanged.applying(to: profile))
        XCTAssertEqual(unchanged.profileImageURL, profile.profileImageURL)

        let replaced = try XCTUnwrap(
            ProfileImageEditState.replacement.applying(to: profile, replacementURL: "https://storage.example.com/users/test/new-profile.jpg")
        )
        XCTAssertEqual(replaced.profileImageURL, "https://storage.example.com/users/test/new-profile.jpg")
        XCTAssertNil(ProfileImageEditState.replacement.applying(to: profile))

        let removed = try XCTUnwrap(ProfileImageEditState.removal.applying(to: profile))
        XCTAssertNil(removed.profileImageURL)

        profile.profileImageURL = nil
        XCTAssertNil(ProfileImageEditState.removal.applying(to: profile)?.profileImageURL)
    }

    func testPrivacyPolicyUsesCanonicalURLWithoutLanguageFragment() {
        XCTAssertEqual(LegalLinks.privacyPolicy.absoluteString, "https://wickedrecipeprivacy.netlify.app/")
        XCTAssertNil(LegalLinks.privacyPolicy.fragment)
    }

    func testAccountDeletionResetsAppPreferencesWithoutClearingOtherDefaults() {
        let suiteName = "AppPreferenceStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set("pl", forKey: "appLanguagePreference")
        defaults.set("pounds", forKey: "weightUnitPreference")
        defaults.set(["weekStartDay": 1], forKey: "UserPreferences.test-user")
        defaults.set("keep", forKey: "unrelatedTestValue")

        AppPreferenceStore.resetAfterAccountDeletion(defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "appLanguagePreference"))
        XCTAssertNil(defaults.object(forKey: "weightUnitPreference"))
        XCTAssertNil(defaults.object(forKey: "UserPreferences.test-user"))
        XCTAssertEqual(defaults.string(forKey: "unrelatedTestValue"), "keep")
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testOpenFoodFactsSearchRateLimiterQueuesAfterTenPerMinuteLimit() async throws {
        let limiter = OpenFoodFactsSearchRateLimiter(maximumRequests: 1, interval: 0.05)
        let start = Date()

        try await limiter.waitForTurn()
        try await limiter.waitForTurn()

        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.04)
    }

    func testEFSAWaterReferenceIsSeparateFromWeightActivityAndDietEstimates() throws {
        let woman = makeProfile(age: 30, sex: "woman", activity: "inactive", weight: 50, height: 160)
        var changedInputs = woman
        changedInputs.weight = 120
        changedInputs.activityLevel = "veryActive"
        changedInputs.selectedDiets = ["highProtein", "highFiber", "vegan"]

        XCTAssertEqual(woman.hydrationAssessment()?.efsaReference?.totalWaterMlPerDay, 2_000)
        XCTAssertEqual(changedInputs.hydrationAssessment()?.efsaReference?.totalWaterMlPerDay, 2_000)
        XCTAssertEqual(
            makeProfile(age: 30, sex: "man", activity: "active", weight: 70, height: 175)
                .hydrationAssessment()?.efsaReference?.totalWaterMlPerDay,
            2_500
        )
    }

    func testEFSAWaterReferenceValuesAndSupportedLifeStageAdjustments() throws {
        XCTAssertEqual(HydrationCalculationService.efsaReference(sex: .female)?.totalWaterMlPerDay, 2_000)
        XCTAssertEqual(HydrationCalculationService.efsaReference(sex: .male)?.totalWaterMlPerDay, 2_500)

        let pregnancy = try XCTUnwrap(
            HydrationCalculationService.efsaReference(sex: .female, lifeStage: .pregnancy)
        )
        let lactation = try XCTUnwrap(
            HydrationCalculationService.efsaReference(sex: .female, lifeStage: .lactation)
        )
        XCTAssertEqual(pregnancy.totalWaterMlPerDay, 2_300)
        if case .pregnancy = pregnancy.lifeStage {
            // Expected life stage.
        } else {
            XCTFail("Pregnancy adjustment should retain its life-stage provenance.")
        }
        XCTAssertEqual(lactation.totalWaterMlPerDay, 2_700)
        if case .lactation = lactation.lifeStage {
            // Expected life stage.
        } else {
            XCTFail("Lactation adjustment should retain its life-stage provenance.")
        }
        XCTAssertNil(HydrationCalculationService.efsaReference(sex: .male, lifeStage: .pregnancy))
        XCTAssertNil(HydrationCalculationService.efsaReference(sex: .male, lifeStage: .lactation))
    }

    func testWeightBasedFluidEstimateUsesThirtyMlPerKgFor60To80Kg() throws {
        let expected: [(weight: Double, milliliters: Double)] = [
            (60, 1_800),
            (70, 2_100),
            (80, 2_400)
        ]

        for item in expected {
            let profile = makeProfile(
                age: 30,
                sex: "woman",
                activity: "inactive",
                weight: item.weight,
                height: 180
            )
            let estimate = try XCTUnwrap(profile.hydrationAssessment()?.dailyFluidEstimate)
            XCTAssertEqual(estimate.estimatedMlPerDay, item.milliliters)
            XCTAssertEqual(estimate.weightKgUsed, item.weight)
            if case .currentBodyWeight = estimate.weightSource {
                // Current weight is appropriate below BMI 25.
            } else {
                XCTFail("Expected the current body weight to be used for \(item.weight) kg.")
            }
        }
    }

    func testOverweightFluidEstimateRequiresAValidProvidedReferenceWeight() throws {
        var profile = makeProfile(age: 30, sex: "woman", activity: "inactive", weight: 100, height: 170)
        var assessment = try XCTUnwrap(profile.hydrationAssessment())
        XCTAssertNil(assessment.dailyFluidEstimate)
        XCTAssertEqual(assessment.fluidEstimateUnavailableReason, .referenceWeightRequiredForBMI25OrHigher)

        profile.referenceWeightKg = 75
        assessment = try XCTUnwrap(profile.hydrationAssessment())
        let estimate = try XCTUnwrap(assessment.dailyFluidEstimate)
        XCTAssertEqual(estimate.estimatedMlPerDay, 2_250)
        XCTAssertEqual(estimate.weightKgUsed, 75)
        if case .providedReferenceWeight = estimate.weightSource {
            // The supplied reference weight is used for BMI 25 or higher.
        } else {
            XCTFail("Expected the supplied reference weight to be used.")
        }

        for invalidReferenceWeight in [0, -1, 29.9, 100, 301, .nan, .infinity] {
            profile.referenceWeightKg = invalidReferenceWeight
            let invalidAssessment = try XCTUnwrap(profile.hydrationAssessment())
            XCTAssertNil(invalidAssessment.dailyFluidEstimate, "Invalid reference weight: \(invalidReferenceWeight)")
            XCTAssertEqual(invalidAssessment.fluidEstimateUnavailableReason, .validReferenceWeightRequired)
        }
    }

    func testInvalidBodyMeasurementsDoNotProduceWeightBasedFluidEstimate() throws {
        var profile = makeProfile(age: 30, sex: "woman", activity: "inactive", weight: 70, height: 175)

        for invalidWeight in [0, -1, 29.9, 300.1, .nan, .infinity] {
            profile.weight = invalidWeight
            let assessment = try XCTUnwrap(profile.hydrationAssessment())
            XCTAssertNil(assessment.dailyFluidEstimate, "Invalid current weight: \(invalidWeight)")
            XCTAssertEqual(assessment.fluidEstimateUnavailableReason, .validHeightAndWeightRequired)
        }

        profile.weight = 70
        for invalidHeight in [0, -1, 119.9, 250.1, .nan, .infinity] {
            profile.height = invalidHeight
            let assessment = try XCTUnwrap(profile.hydrationAssessment())
            XCTAssertNil(assessment.dailyFluidEstimate, "Invalid height: \(invalidHeight)")
            XCTAssertEqual(assessment.fluidEstimateUnavailableReason, .validHeightAndWeightRequired)
        }
    }

    func testAdolescentReceivesEFSAReferenceButNoAdultWeightEstimate() throws {
        let profile = makeProfile(age: 16, sex: "woman", activity: "active", weight: 55, height: 165)
        let assessment = try XCTUnwrap(profile.hydrationAssessment())

        XCTAssertEqual(assessment.efsaReference?.totalWaterMlPerDay, 2_000)
        XCTAssertNil(assessment.dailyFluidEstimate)
        XCTAssertEqual(assessment.fluidEstimateUnavailableReason, .adultEstimateOnly)
    }

    func testHydrationAssessmentRecalculatesWithProfileChangesWithoutActivityMultiplier() throws {
        var profile = makeProfile(age: 30, sex: "woman", activity: "inactive", weight: 70, height: 180)
        let initial = try XCTUnwrap(profile.hydrationAssessment())

        profile.activityLevel = "veryActive"
        let changedActivity = try XCTUnwrap(profile.hydrationAssessment())
        XCTAssertEqual(changedActivity.dailyFluidEstimate?.estimatedMlPerDay, initial.dailyFluidEstimate?.estimatedMlPerDay)
        XCTAssertEqual(changedActivity.efsaReference?.totalWaterMlPerDay, initial.efsaReference?.totalWaterMlPerDay)

        profile.weight = 72
        let changedWeight = try XCTUnwrap(profile.hydrationAssessment())
        XCTAssertEqual(changedWeight.dailyFluidEstimate?.estimatedMlPerDay, 2_160)

        profile.gender = "man"
        let changedReferenceCategory = try XCTUnwrap(profile.hydrationAssessment())
        XCTAssertEqual(changedReferenceCategory.efsaReference?.totalWaterMlPerDay, 2_500)
        XCTAssertEqual(changedReferenceCategory.dailyFluidEstimate?.estimatedMlPerDay, 2_160)
    }

    func testExerciseHydrationEstimateUsesMeasuredSessionInputs() throws {
        let input = ExerciseHydrationInput(
            preExerciseWeightKg: 70,
            postExerciseWeightKg: 69.5,
            durationMinutes: 60,
            fluidConsumedMl: 500,
            urineOutputMl: 100
        )
        let estimate = try XCTUnwrap(ExerciseHydrationCalculator.estimate(from: input))

        XCTAssertEqual(estimate.estimatedSweatLossLiters, 0.9, accuracy: 0.0001)
        XCTAssertEqual(estimate.estimatedSweatRateLitersPerHour, 0.9, accuracy: 0.0001)
        XCTAssertEqual(estimate.bodyMassLossLiters, 0.5, accuracy: 0.0001)
        XCTAssertEqual(estimate.recoveryFluidRangeMl?.lowerBound, 500)
        XCTAssertEqual(estimate.recoveryFluidRangeMl?.upperBound, 600)

        let shorterSession = ExerciseHydrationInput(
            preExerciseWeightKg: 70,
            postExerciseWeightKg: 69.5,
            durationMinutes: 30,
            fluidConsumedMl: 500,
            urineOutputMl: 100
        )
        XCTAssertEqual(
            try XCTUnwrap(ExerciseHydrationCalculator.estimate(from: shorterSession)).estimatedSweatRateLitersPerHour,
            1.8,
            accuracy: 0.0001
        )
    }

    func testExerciseHydrationAccountsForFluidAndUrineAndOnlyShowsRecoveryWithMassLoss() throws {
        let input = ExerciseHydrationInput(
            preExerciseWeightKg: 70,
            postExerciseWeightKg: 70,
            durationMinutes: 30,
            fluidConsumedMl: 250,
            urineOutputMl: 50
        )
        let estimate = try XCTUnwrap(ExerciseHydrationCalculator.estimate(from: input))
        XCTAssertEqual(estimate.estimatedSweatLossLiters, 0.2, accuracy: 0.0001)
        XCTAssertEqual(estimate.estimatedSweatRateLitersPerHour, 0.4, accuracy: 0.0001)
        XCTAssertNil(estimate.recoveryFluidRangeMl)

        let noPositiveSweatLoss = ExerciseHydrationInput(
            preExerciseWeightKg: 70,
            postExerciseWeightKg: 70,
            durationMinutes: 30,
            fluidConsumedMl: 0,
            urineOutputMl: 100
        )
        XCTAssertNil(ExerciseHydrationCalculator.estimate(from: noPositiveSweatLoss))
    }

    func testExerciseHydrationRejectsInvalidOrIncompleteInputs() {
        let valid = ExerciseHydrationInput(
            preExerciseWeightKg: 70,
            postExerciseWeightKg: 69.5,
            durationMinutes: 60,
            fluidConsumedMl: 0,
            urineOutputMl: 0
        )
        XCTAssertNotNil(ExerciseHydrationCalculator.estimate(from: valid))

        let invalidInputs = [
            ExerciseHydrationInput(preExerciseWeightKg: 70, postExerciseWeightKg: 69, durationMinutes: 0, fluidConsumedMl: 0, urineOutputMl: 0),
            ExerciseHydrationInput(preExerciseWeightKg: 70, postExerciseWeightKg: 69, durationMinutes: -1, fluidConsumedMl: 0, urineOutputMl: 0),
            ExerciseHydrationInput(preExerciseWeightKg: 70, postExerciseWeightKg: 69, durationMinutes: 60, fluidConsumedMl: -1, urineOutputMl: 0),
            ExerciseHydrationInput(preExerciseWeightKg: 70, postExerciseWeightKg: 69, durationMinutes: 60, fluidConsumedMl: 0, urineOutputMl: -1),
            ExerciseHydrationInput(preExerciseWeightKg: .nan, postExerciseWeightKg: 69, durationMinutes: 60, fluidConsumedMl: 0, urineOutputMl: 0),
            ExerciseHydrationInput(preExerciseWeightKg: 70, postExerciseWeightKg: .infinity, durationMinutes: 60, fluidConsumedMl: 0, urineOutputMl: 0),
            ExerciseHydrationInput(preExerciseWeightKg: 29, postExerciseWeightKg: 28, durationMinutes: 60, fluidConsumedMl: 0, urineOutputMl: 0)
        ]

        for input in invalidInputs {
            XCTAssertNil(ExerciseHydrationCalculator.estimate(from: input))
        }
    }

    func testAdultMacroGuidanceUsesAMDRRangesNotSingleTargets() throws {
        let profile = makeProfile(age: 30, sex: "man", activity: "inactive", weight: 70, height: 175)
        let macros = try XCTUnwrap(profile.calculateMacrosIfProfileComplete())

        XCTAssertEqual(macros.proteinG.lowerGrams, 2552.67 * 0.10 / 4, accuracy: 0.01)
        XCTAssertEqual(macros.proteinG.upperGrams, 2552.67 * 0.35 / 4, accuracy: 0.01)
        XCTAssertEqual(macros.fatG.lowerGrams, 2552.67 * 0.20 / 9, accuracy: 0.01)
        XCTAssertEqual(macros.carbsG.upperGrams, 2552.67 * 0.65 / 4, accuracy: 0.01)
    }

    func testProfileMeasurementInputAcceptsCommaAndPeriodDecimalSeparators() {
        XCTAssertEqual(ProfileMeasurementInput.parse("70,5"), 70.5)
        XCTAssertEqual(ProfileMeasurementInput.parse("70.5"), 70.5)
        XCTAssertEqual(ProfileMeasurementInput.parse("1.234,5"), 1234.5)
        XCTAssertNil(ProfileMeasurementInput.parse(""))
        XCTAssertNil(ProfileMeasurementInput.parse("not a number"))
    }

    // MARK: - Recipe Model Tests
    
    /// Tests that ingredients are correctly formatted for the Nutrition API.
    func testIngredientDescriptionForAPI() {
        XCTAssertEqual(Ingredient(name: "Flour", quantity: 1.55, unit: "cups").descriptionForAPI, "1.55 cups Flour")
        XCTAssertEqual(Ingredient(name: "Salt", quantity: 0.25, unit: "tsp").descriptionForAPI, "0.25 tsp Salt")
        XCTAssertEqual(Ingredient(name: "Oil", quantity: 2.5, unit: "tbsp").descriptionForAPI, "2.5 tbsp Oil")
        XCTAssertEqual(Ingredient(name: "Eggs", quantity: 2, unit: "piece").descriptionForAPI, "2 piece Eggs")
    }

    @MainActor
    func testIngredientQuantityInputSupportsTwoDecimalsAndLocaleSeparators() throws {
        let germanLocale = Locale(identifier: "de_DE")
        let englishLocale = Locale(identifier: "en_US")

        let commaInput = IngredientQuantityFormatter.sanitizedInput("0.25", locale: germanLocale)
        XCTAssertEqual(commaInput, "0,25")
        XCTAssertEqual(IngredientQuantityFormatter.parsedInput(commaInput, locale: germanLocale), 0.25)

        let periodInput = IngredientQuantityFormatter.sanitizedInput("0,25", locale: englishLocale)
        XCTAssertEqual(periodInput, "0.25")
        XCTAssertEqual(IngredientQuantityFormatter.parsedInput(periodInput, locale: englishLocale), 0.25)

        XCTAssertEqual(IngredientQuantityFormatter.sanitizedInput("1.237", locale: englishLocale), "1.23")
        XCTAssertEqual(IngredientQuantityFormatter.formatted(0.25, locale: germanLocale), "0,25")

        let trailingZeroInput = IngredientQuantityFormatter.sanitizedInput("2.50", locale: englishLocale)
        XCTAssertEqual(trailingZeroInput, "2.50")
        XCTAssertEqual(IngredientQuantityFormatter.parsedInput(trailingZeroInput, locale: englishLocale), 2.5)
        XCTAssertEqual(IngredientQuantityFormatter.formatted(2.5, locale: englishLocale), "2.5")
        XCTAssertEqual(IngredientQuantityFormatter.formatted(1.25, locale: englishLocale), "1.25")

        let ingredient = Ingredient(name: "Salt", quantity: 0.25, unit: "tsp")
        let data = try JSONEncoder().encode(ingredient)
        let decoded = try JSONDecoder().decode(Ingredient.self, from: data)
        XCTAssertEqual(decoded.quantity, 0.25)
        XCTAssertEqual(decoded.unit, "tsp")
    }

    func testRecipeSelectionStateSupportsMultiSelectCancelAndPruning() {
        var selection = RecipeSelectionState()
        selection.begin(selecting: "recipe-1")
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(selection.selectedRecipeIDs, ["recipe-1"])

        selection.toggle("recipe-2")
        XCTAssertEqual(selection.selectedRecipeIDs, ["recipe-1", "recipe-2"])
        selection.toggle("recipe-1")
        XCTAssertEqual(selection.selectedRecipeIDs, ["recipe-2"])

        selection.retain(validRecipeIDs: ["recipe-2", "recipe-3"])
        XCTAssertEqual(selection.selectedRecipeIDs, ["recipe-2"])

        selection.exit()
        XCTAssertFalse(selection.isActive)
        XCTAssertTrue(selection.selectedRecipeIDs.isEmpty)
    }

    func testRecipeDeletionValidatesOwnershipAndDeduplicatesIDs() throws {
        let ownedRecipe = makeRecipe(id: "recipe-1", userId: "owner")
        let anotherOwnedCopy = makeRecipe(id: "recipe-1", userId: "owner")
        let ids = try RecipeManager.validatedRecipeIDs(
            recipes: [ownedRecipe, anotherOwnedCopy],
            authenticatedUserID: "owner"
        )
        XCTAssertEqual(ids, ["recipe-1"])

        XCTAssertThrowsError(
            try RecipeManager.validatedRecipeIDs(
                recipes: [ownedRecipe],
                authenticatedUserID: "another-user"
            )
        ) { error in
            XCTAssertEqual(error as? RecipeDeletionError, .ownershipMismatch)
        }
    }

    /// Tests the total intake calculation in a WaterRecord.
    func testWaterRecordTotalIntake() {
        // Given: A record with multiple entries
        let entries = [
            WaterEntry(amountMl: 250),
            WaterEntry(amountMl: 500)
        ]
        let record = WaterRecord(userId: "u1", entries: entries, amountMl: 0, timestamp: Date())
        
        // Then: Total should be sum of entries
        XCTAssertEqual(record.totalIntakeML, 750, "Total logged volume should correctly sum all entries.")
        let legacyFactoredEntry = WaterEntry(amountMl: 1_000, hydrationFactor: 0.5)
        let legacyFactoredRecord = WaterRecord(
            userId: "u1",
            entries: [legacyFactoredEntry],
            amountMl: 1_000,
            timestamp: Date()
        )
        XCTAssertEqual(legacyFactoredRecord.totalIntakeML, 1_000, "Legacy factors must not change logged drink volume.")
    }

    func testWaterDailyTotalsSeparateEntriesByTimestampAcrossDocuments() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let october22 = try waterTestDate("2026-10-22T12:00:00Z")
        let october23 = try waterTestDate("2026-10-23T12:00:00Z")

        // The third entry reproduces the legacy midnight bug: it has an October 23
        // timestamp but was saved in the October 22 document.
        let records = [makeWaterRecord(
            documentID: "2026-10-22",
            entries: [
                WaterEntry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000040")!, amountMl: 40,
                           timestamp: try waterTestDate("2026-10-22T09:00:00Z")),
                WaterEntry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000150")!, amountMl: 150,
                           timestamp: try waterTestDate("2026-10-22T15:00:00Z")),
                WaterEntry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000023")!, amountMl: 150,
                           timestamp: try waterTestDate("2026-10-23T08:00:00Z"))
            ]
        )]

        XCTAssertEqual(WaterIntakeDay.total(in: records, on: october22, calendar: calendar), 190)
        XCTAssertEqual(WaterIntakeDay.total(in: records, on: october23, calendar: calendar), 150)
        XCTAssertEqual(WaterIntakeDay.entries(in: records).reduce(0) { $0 + $1.amountMl }, 340)
        XCTAssertEqual(WaterIntakeDay.documentID(for: october22, calendar: calendar), "2026-10-22")
        XCTAssertEqual(WaterIntakeDay.documentID(for: october23, calendar: calendar), "2026-10-23")
    }

    func testWaterLogOnNextDayUsesNewDocumentAndPreservesPreviousDay() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let october22 = try waterTestDate("2026-10-22T12:00:00Z")
        let october23 = try waterTestDate("2026-10-23T08:00:00Z")
        let previousEntries = [
            WaterEntry(amountMl: 40, timestamp: try waterTestDate("2026-10-22T09:00:00Z")),
            WaterEntry(amountMl: 150, timestamp: try waterTestDate("2026-10-22T15:00:00Z"))
        ]
        let recordsBeforeAdd = [makeWaterRecord(documentID: "2026-10-22", entries: previousEntries)]
        let newEntry = WaterEntry(amountMl: 150, timestamp: october23)
        let destinationID = WaterIntakeDay.documentID(for: newEntry.timestamp, calendar: calendar)
        let recordsAfterAdd = WaterIntakeDay.appending(
            newEntry,
            documentID: destinationID,
            to: recordsBeforeAdd,
            userId: "water-test-user"
        )

        XCTAssertEqual(destinationID, "2026-10-23")
        XCTAssertNotEqual(destinationID, recordsBeforeAdd[0].id)
        XCTAssertEqual(recordsBeforeAdd[0].entries, previousEntries)
        XCTAssertEqual(WaterIntakeDay.total(in: recordsAfterAdd, on: october22, calendar: calendar), 190)
        XCTAssertEqual(WaterIntakeDay.total(in: recordsAfterAdd, on: october23, calendar: calendar), 150)
    }

    func testWaterDailyTotalCountsUniqueSameDayEntriesOnceAndSwitchesDates() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let october22 = try waterTestDate("2026-10-22T12:00:00Z")
        let october23 = try waterTestDate("2026-10-23T12:00:00Z")
        let repeated = WaterEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000250")!,
            amountMl: 250,
            timestamp: try waterTestDate("2026-10-22T10:00:00Z")
        )
        let records = [
            makeWaterRecord(documentID: "2026-10-22", entries: [
                repeated,
                repeated,
                WaterEntry(amountMl: 40, timestamp: try waterTestDate("2026-10-22T11:00:00Z")),
                WaterEntry(amountMl: 150, timestamp: try waterTestDate("2026-10-23T11:00:00Z"))
            ])
        ]

        XCTAssertEqual(WaterIntakeDay.total(in: records, on: october22, calendar: calendar), 290)
        XCTAssertEqual(WaterIntakeDay.total(in: records, on: october23, calendar: calendar), 150)
        XCTAssertEqual(WaterIntakeDay.total(in: records, on: october22, calendar: calendar), 290)
    }

    func testWaterDayKeysAndTotalsRespectLocalMidnightAndDaylightSavingTime() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let calendar = waterTestCalendar(timeZone: timezone)
        let beforeMidnight = try waterTestDate("2026-03-08T07:59:59Z")
        let afterMidnight = try waterTestDate("2026-03-08T08:00:00Z")
        let afterDaylightSavingTransition = try waterTestDate("2026-03-08T10:00:00Z")
        let start = try XCTUnwrap(WaterIntakeDay.interval(containing: afterMidnight, calendar: calendar))

        XCTAssertEqual(WaterIntakeDay.documentID(for: beforeMidnight, calendar: calendar), "2026-03-07")
        XCTAssertEqual(WaterIntakeDay.documentID(for: afterMidnight, calendar: calendar), "2026-03-08")
        XCTAssertEqual(start.duration, 23 * 60 * 60, accuracy: 0.01)
        XCTAssertFalse(WaterIntakeDay.contains(beforeMidnight, on: afterMidnight, calendar: calendar))
        XCTAssertTrue(WaterIntakeDay.contains(afterDaylightSavingTransition, on: afterMidnight, calendar: calendar))
    }

    func testHydrationAnalyticsUsesEarliestValidEntryAndKeepsGapsOutOfRecordedAverages() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw")))
        let day27 = try fixedDate(2026, 10, 27, calendar: calendar)
        let day29 = try fixedDate(2026, 10, 29, calendar: calendar)
        let day30 = try fixedDate(2026, 10, 30, calendar: calendar)
        let asOf = try fixedDate(2026, 10, 31, calendar: calendar)
        let repeatedID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let records = [
            makeWaterRecord(
                documentID: "2026-10-27",
                entries: [WaterEntry(id: repeatedID, amountMl: 250, timestamp: day27)],
                targetDate: day27,
                targetMl: 200,
                targetRecordedAt: day27
            ),
            makeWaterRecord(
                documentID: "2026-10-29",
                entries: [
                    WaterEntry(id: repeatedID, amountMl: 999, timestamp: day29),
                    WaterEntry(amountMl: 1_500, timestamp: day29),
                    WaterEntry(amountMl: .nan, timestamp: day29),
                    WaterEntry(amountMl: .infinity, timestamp: day29)
                ],
                targetDate: day29,
                targetMl: 1_000,
                targetRecordedAt: day29
            ),
            makeWaterRecord(
                documentID: "2026-10-30",
                entries: [WaterEntry(amountMl: 500, timestamp: day30)],
                targetDate: day30,
                targetMl: 700,
                targetRecordedAt: day30
            )
        ]

        let result = HydrationAnalyticsService.summarize(records: records, calendar: calendar, asOf: asOf)

        XCTAssertEqual(result.trackingStartDate, calendar.startOfDay(for: day27))
        XCTAssertEqual(result.calendarDaysCovered, 5)
        XCTAssertEqual(result.daysWithRecordedIntake, 3)
        XCTAssertEqual(result.daysWithoutRecordedIntake, 2)
        XCTAssertEqual(result.totalRecordedBeverageVolumeMl, 2_250, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(result.averagePerRecordedDayMl), 750, accuracy: 0.001)
        XCTAssertEqual(result.highestIntakeDay?.totalBeverageVolumeMl, 1_500)
        XCTAssertEqual(result.lowestIntakeDay?.totalBeverageVolumeMl, 250)
        XCTAssertEqual(result.eligibleGoalDays, 3)
        XCTAssertEqual(result.daysMeetingGoal, 2)
        XCTAssertEqual(try XCTUnwrap(result.goalAchievementRate), 2.0 / 3.0, accuracy: 0.000_001)
        XCTAssertEqual(result.longestConsecutiveTrackedGoalDays, 1, "An unrecorded calendar day breaks a tracked streak.")
        XCTAssertEqual(result.last7DayEligibleDays, 3)
        XCTAssertEqual(result.last7DayGoalDays, 2)
    }

    func testHydrationAnalyticsUsesLatestSavedTargetAndNeverBackfillsMissingTargets() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let day = try fixedDate(2026, 10, 30, calendar: calendar)
        let asOf = try fixedDate(2026, 10, 31, calendar: calendar)
        let entry = WaterEntry(amountMl: 750, timestamp: day)
        let records = [
            makeWaterRecord(documentID: "2026-10-30", entries: [entry]),
            makeWaterRecord(
                documentID: "target-old",
                entries: [],
                targetDate: day,
                targetMl: 500,
                targetRecordedAt: try fixedLocalTime(on: day, hour: 9, minute: 0, calendar: calendar)
            ),
            makeWaterRecord(
                documentID: "target-new",
                entries: [],
                targetDate: day,
                targetMl: 1_000,
                targetRecordedAt: try fixedLocalTime(on: day, hour: 10, minute: 0, calendar: calendar)
            )
        ]

        let result = HydrationAnalyticsService.summarize(records: records, calendar: calendar, asOf: asOf)

        XCTAssertEqual(result.dailySummaries.first?.targetMl, 1_000)
        XCTAssertEqual(result.dailySummaries.first?.metTarget, false)
        XCTAssertEqual(result.eligibleGoalDays, 1)
        XCTAssertEqual(result.daysMeetingGoal, 0)
        XCTAssertEqual(result.daysWithoutRecordedIntake, 1)

        let noHistoricalTarget = HydrationAnalyticsService.summarize(
            records: [makeWaterRecord(documentID: "2026-10-30", entries: [entry])],
            calendar: calendar,
            asOf: asOf
        )
        XCTAssertNil(noHistoricalTarget.dailySummaries.first?.targetMl)
        XCTAssertNil(noHistoricalTarget.goalAchievementRate)
    }

    func testHydrationAnalyticsGroupsByLocalDaysAcrossDaylightSavingBoundary() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let beforeLocalMidnight = WaterEntry(
            amountMl: 250,
            timestamp: try waterTestDate("2026-03-08T07:59:59Z")
        )
        let afterLocalMidnight = WaterEntry(
            amountMl: 500,
            timestamp: try waterTestDate("2026-03-08T08:00:00Z")
        )
        let asOf = try waterTestDate("2026-03-08T20:00:00Z")

        let result = HydrationAnalyticsService.summarize(
            records: [makeWaterRecord(documentID: "legacy", entries: [beforeLocalMidnight, afterLocalMidnight])],
            calendar: calendar,
            asOf: asOf
        )

        XCTAssertEqual(result.daysWithRecordedIntake, 2)
        XCTAssertEqual(result.calendarDaysCovered, 2)
        XCTAssertEqual(result.dailySummaries.map(\.totalBeverageVolumeMl), [250, 500])
        XCTAssertEqual(result.dailySummaries.map { calendar.component(.day, from: $0.date) }, [7, 8])
    }

    func testHydrationDailyWeeklyAndMonthlyTrendsUseRecordedPeriodsAndCompareCompleteMonths() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        let calendar = MealPlanningCalendar.configured(locale: Locale(identifier: "pl_PL"), firstWeekday: 2, base: waterTestCalendar(timeZone: timezone))
        let samples: [(Int, Int, Int, Double)] = [
            (2026, 9, 1, 300),
            (2026, 9, 21, 100),
            (2026, 9, 28, 200),
            (2026, 10, 5, 300),
            (2026, 10, 12, 400)
        ]
        let records = try samples.map { year, month, day, amount in
            let date = try fixedDate(year, month, day, calendar: calendar)
            return makeWaterRecord(
                documentID: WaterIntakeDay.documentID(for: date, calendar: calendar),
                entries: [WaterEntry(amountMl: amount, timestamp: date)]
            )
        }
        let asOf = try fixedDate(2026, 10, 31, calendar: calendar)
        let result = HydrationAnalyticsService.summarize(records: records, calendar: calendar, asOf: asOf)

        let weekly = try XCTUnwrap(result.weeklySummaries.first { calendar.component(.day, from: $0.startDate) == 28 && calendar.component(.month, from: $0.startDate) == 9 })
        XCTAssertEqual(calendar.component(.weekday, from: weekly.startDate), 2)
        XCTAssertEqual(weekly.recordedDays, 1)
        XCTAssertEqual(try XCTUnwrap(weekly.averageDifferenceFromPreviousPeriodMl), 100, accuracy: 0.001)
        XCTAssertEqual(result.monthlySummaries.count, 2)
        let october = try XCTUnwrap(result.monthlySummaries.first { calendar.component(.month, from: $0.startDate) == 10 })
        XCTAssertEqual(october.recordedDays, 2)
        XCTAssertEqual(october.averagePerRecordedDayMl, 350)
        XCTAssertEqual(try XCTUnwrap(october.averageDifferenceFromPreviousPeriodMl), 150, accuracy: 0.001)

        let range = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: fixedDate(2026, 10, 5, calendar: calendar)))
        let rows = HydrationAnalyticsService.dailySummaries(in: range, snapshot: result, calendar: calendar)
        XCTAssertEqual(rows.map(\.totalBeverageVolumeMl), [300])
        XCTAssertEqual(rows.map { calendar.component(.weekday, from: $0.date) }, [2])
    }

    func testHydrationEditAndDeleteHelpersRecalculateFromUpdatedRecords() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let firstDay = try fixedDate(2026, 10, 30, calendar: calendar)
        let secondDay = try fixedDate(2026, 10, 31, calendar: calendar)
        let original = WaterEntry(amountMl: 300, timestamp: firstDay)
        let originalRecords = [makeWaterRecord(documentID: "2026-10-30", entries: [original])]
        var edited = original
        edited.amountMl = 900
        edited.timestamp = secondDay

        let updatedRecords = WaterIntakeDay.replacing(edited, in: originalRecords, userId: "water-test-user", calendar: calendar)
        let editedSummary = HydrationAnalyticsService.summarize(records: updatedRecords, calendar: calendar, asOf: secondDay)
        XCTAssertEqual(updatedRecords.count, 2, "The old calendar document remains with its entry removed.")
        XCTAssertTrue(updatedRecords.contains { $0.id == "2026-10-30" && $0.entries.isEmpty })
        XCTAssertEqual(updatedRecords.first?.id, "2026-10-31")
        XCTAssertEqual(editedSummary.totalRecordedBeverageVolumeMl, 900)
        XCTAssertEqual(editedSummary.trackingStartDate, calendar.startOfDay(for: secondDay))

        let deletedRecords = WaterIntakeDay.removing(entryID: edited.id, from: updatedRecords)
        let deletedSummary = HydrationAnalyticsService.summarize(records: deletedRecords, calendar: calendar, asOf: secondDay)
        XCTAssertNil(deletedSummary.trackingStartDate)
        XCTAssertEqual(deletedSummary.totalRecordedBeverageVolumeMl, 0)
    }

    func testMealCalendarModeChangesPreserveDateAndPeriodNavigationUsesSelectedMode() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        let calendar = MealPlanningCalendar.configured(
            locale: Locale(identifier: "pl_PL"),
            firstWeekday: 2,
            base: waterTestCalendar(timeZone: timezone)
        )
        let selected = try fixedDate(2026, 11, 1, calendar: calendar)
        var selection = MealPlannerCalendarSelection(selectedDate: selected, viewMode: .month, calendar: calendar)
        let selectedDay = calendar.startOfDay(for: selected)

        selection.selectViewMode(.week)
        XCTAssertEqual(selection.selectedDate, selectedDay)
        let selectedWeek = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: selection.selectedDate, calendar: calendar))
        XCTAssertEqual(calendar.component(.weekday, from: selectedWeek.startDate), 2, "Polish weeks begin on Monday.")
        XCTAssertTrue(selectedWeek.contains(selection.selectedDate, calendar: calendar))

        selection.navigate(by: -1, calendar: calendar)
        XCTAssertEqual(selection.selectedDate, calendar.startOfDay(for: try fixedDate(2026, 10, 25, calendar: calendar)))
        selection.navigate(by: 1, calendar: calendar)
        XCTAssertEqual(selection.selectedDate, selectedDay)

        selection.selectViewMode(.day)
        selection.navigate(by: 1, calendar: calendar)
        let novemberSecond = try fixedDate(2026, 11, 2, calendar: calendar)
        XCTAssertEqual(selection.selectedDate, calendar.startOfDay(for: novemberSecond))

        selection.selectViewMode(.month)
        XCTAssertEqual(selection.selectedDate, calendar.startOfDay(for: novemberSecond))
        selection.returnToToday(selected, calendar: calendar)
        XCTAssertEqual(selection.selectedDate, selectedDay)

        selection.selectDate(try fixedDate(2026, 1, 31, calendar: calendar), calendar: calendar)
        selection.navigate(by: 1, calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: selection.selectedDate), 2)
        XCTAssertEqual(calendar.component(.day, from: selection.selectedDate), 28)
    }

    func testMealCalendarSelectionKeepsPlannedEntriesAcrossModeSwitchesAndReduceMotion() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let date = try fixedDate(2026, 10, 30, calendar: calendar)
        let entry = makePlannedMeal(id: "meal", recipeID: "recipe", date: date)
        let week = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: date, calendar: calendar))
        var selection = MealPlannerCalendarSelection(selectedDate: date, calendar: calendar)

        for mode in MealPlannerCalendarViewMode.allCases {
            selection.selectViewMode(mode)
            XCTAssertEqual(MealPlanningCalendar.entries([entry], in: week, calendar: calendar).map(\.id), ["meal"])
            XCTAssertEqual(selection.selectedDate, calendar.startOfDay(for: date))
        }

        XCTAssertEqual(MealPlannerCalendarMotion.duration(reduceMotion: true), 0)
        XCTAssertGreaterThan(MealPlannerCalendarMotion.duration(reduceMotion: false), 0)
    }
    
    // MARK: - Date Extension Tests
    
    /// Tests the startOfDay extension used in the Meal Planner.
    func testDateStartOfDay() {
        // Given: A specific time during the day
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        let someTime = formatter.date(from: "2025/11/18 15:45")!
        
        // When: Getting start of day
        let start = someTime.startOfDay
        
        // Then: Time components should be zero
        let components = Calendar.current.dateComponents([.hour, .minute], from: start)
        XCTAssertEqual(components.hour, 0)
        XCTAssertEqual(components.minute, 0)
    }

    // MARK: - Meal Planning Calendar Tests

    func testPolishCalendarWeeksStartOnMondayAndContainSevenLocalDays() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var base = Calendar(identifier: .gregorian)
        base.timeZone = timezone
        let polishCalendar = MealPlanningCalendar.configured(
            locale: Locale(identifier: "pl_PL"),
            base: base
        )
        let sunday = try fixedDate(2026, 3, 29, calendar: polishCalendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: sunday, calendar: polishCalendar))
        let dates = MealPlanningCalendar.dates(in: range, calendar: polishCalendar)

        XCTAssertEqual(polishCalendar.firstWeekday, 2)
        XCTAssertEqual(dates.count, 7)
        XCTAssertEqual(polishCalendar.component(.weekday, from: dates.first!), 2)
        XCTAssertEqual(polishCalendar.component(.weekday, from: dates.last!), 1)
        XCTAssertEqual(range.lastDay(calendar: polishCalendar), dates.last)
        XCTAssertEqual(range.endDateExclusive.timeIntervalSince(range.startDate), 167 * 60 * 60, accuracy: 1)
    }

    func testMealCalendarMonthBoundariesLeapYearsAndClampedNavigation() throws {
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let february = try fixedDate(2024, 2, 14, calendar: calendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .month, containing: february, calendar: calendar))
        XCTAssertEqual(MealPlanningCalendar.dates(in: range, calendar: calendar).count, 29)
        XCTAssertEqual(calendar.component(.day, from: range.lastDay(calendar: calendar)), 29)

        let january31 = try fixedDate(2024, 1, 31, calendar: calendar)
        let february29 = try XCTUnwrap(MealPlanningCalendar.monthDate(byAdding: 1, to: january31, calendar: calendar))
        XCTAssertEqual(calendar.component(.month, from: february29), 2)
        XCTAssertEqual(calendar.component(.day, from: february29), 29)
    }

    func testMealEntriesAreFilteredByInclusiveLocalCalendarPeriod() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        calendar.locale = Locale(identifier: "pl_PL")
        calendar.firstWeekday = 2
        let anchor = try fixedDate(2026, 3, 29, calendar: calendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: anchor, calendar: calendar))
        let monday = try fixedDate(2026, 3, 23, calendar: calendar)
        let nextMonday = try fixedDate(2026, 3, 30, calendar: calendar)
        let inside = makePlannedMeal(id: "inside", recipeID: "recipe", date: monday)
        let lastDayLate = try fixedLocalTime(on: range.lastDay(calendar: calendar), hour: 23, minute: 59, calendar: calendar)
        let sunday = makePlannedMeal(id: "last-day", recipeID: "recipe", date: lastDayLate)
        let outside = makePlannedMeal(id: "outside", recipeID: "recipe", date: nextMonday)

        let result = MealPlanningCalendar.entries([inside, sunday, outside], in: range, calendar: calendar)
        XCTAssertEqual(Set(result.compactMap(\.id)), ["inside", "last-day"])
    }

    func testDailyNutritionSummaryUsesPlannedServingsForEveryEntry() throws {
        let total = NutritionValues(calories: 2000, carbohydrates: 240, fat: 80, protein: 100)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var recipes: [String: Recipe] = [:]
        for yield in [2, 3, 4, 6] {
            let id = "recipe-\(yield)"
            var recipe = makeMealRecipe(
                id: id, name: "Soup", servings: yield,
                ingredients: [Ingredient(name: "carrot", quantity: 400, unit: "g")]
            )
            recipe.nutrition = NutritionCalculationResult(
                perServing: total.scaled(by: 1 / Double(yield)), servings: yield,
                matchedIngredients: 1, totalIngredients: 1, missingIngredients: []
            ).toStoredNutrition()
            recipes[id] = recipe
        }

        for count in [1, 2, 4] {
            let entry = makePlannedMeal(id: "meal", recipeID: "recipe-4", date: date, servings: count)
            let summary = DailyNutritionSummaryModel.make(for: [entry], recipesById: recipes, target: nil)
            XCTAssertEqual(summary.consumed.calories, 500 * Double(count), accuracy: 0.000_001)
            XCTAssertEqual(summary.consumed.protein, 25 * Double(count), accuracy: 0.000_001)
            XCTAssertEqual(summary.consumed.carbohydrates, 60 * Double(count), accuracy: 0.000_001)
            XCTAssertEqual(summary.consumed.fat, 20 * Double(count), accuracy: 0.000_001)
        }

        let entries = [
            makePlannedMeal(id: "a", recipeID: "recipe-2", date: date, servings: 1, mealType: "breakfast"),
            makePlannedMeal(id: "b", recipeID: "recipe-3", date: date, servings: 2, mealType: "lunch"),
            makePlannedMeal(id: "c", recipeID: "recipe-4", date: date, servings: 1, mealType: "dinner"),
            makePlannedMeal(id: "d", recipeID: "recipe-6", date: date, servings: 3, mealType: "snack"),
            makePlannedMeal(id: "e", recipeID: "recipe-4", date: date, servings: 1, mealType: "snack")
        ]
        let summary = DailyNutritionSummaryModel.make(for: entries, recipesById: recipes, target: nil)
        let factor = 1.0 / 2 + 2.0 / 3 + 1.0 / 4 + 3.0 / 6 + 1.0 / 4
        XCTAssertEqual(summary.consumed.calories, 2000 * factor, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.protein, 100 * factor, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.carbohydrates, 240 * factor, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.fat, 80 * factor, accuracy: 0.000_001)
        XCTAssertEqual(summary.skippedEntries, 0)
        XCTAssertEqual(recipes["recipe-4"]?.servings, 4)
        XCTAssertEqual(recipes["recipe-4"]?.ingredients.first?.quantity, 400)
        XCTAssertEqual(recipes["recipe-4"]?.nutrition?.caloriesPerServing, 500)
    }

    @MainActor
    func testDailyNutritionSummaryRejectsStaleYieldAndKeepsReloadedQuantities() throws {
        var recipe = makeMealRecipe(id: "recipe", name: "Soup", servings: 4, ingredients: [])
        recipe.nutrition = RecipeNutrition(
            caloriesPerServing: 500, carbohydratesPerServing: 60, fatPerServing: 20,
            proteinPerServing: 25, servings: 4, matchedIngredients: 1, totalIngredients: 1,
            missingIngredients: [], calculatedAt: Date()
        )
        let reference = Firestore.firestore().collection("users").document("test-user")
            .collection("mealPlan").document("meal")
        var entry = makePlannedMeal(id: "meal", recipeID: "recipe", date: Date(), servings: 2)
        let data = try Firestore.Encoder().encode(entry)
        entry = try Firestore.Decoder().decode(MealPlanEntry.self, from: data, in: reference)
        let restored = DailyNutritionSummaryModel.make(for: [entry], recipesById: ["recipe": recipe], target: nil)
        XCTAssertEqual(restored.consumed.calories, 1000)
        XCTAssertEqual(restored.consumed.protein, 50)

        recipe.servings = 6
        let stale = DailyNutritionSummaryModel.make(for: [entry], recipesById: ["recipe": recipe], target: nil)
        XCTAssertEqual(stale.outdatedNutritionEntries, 1)
        XCTAssertEqual(stale.consumed.calories, 0)
        XCTAssertEqual(recipe.nutrition?.caloriesPerServing, 500)
    }

    @MainActor
    func testScreenshotRecipesScaleLegacyWholeRecipeNutritionByYield() throws {
        var cake = makeMealRecipe(
            id: "cake", name: "Old Fashioned Caramel Apple Butter Cake with Chocolate Frosting",
            servings: 12, ingredients: []
        )
        cake.nutrition = RecipeNutrition(
            caloriesPerServing: 476.450857198915,
            carbohydratesPerServing: 64.35112391739113,
            fatPerServing: 19.587753327900664,
            proteinPerServing: 15.167150359511734,
            servings: 12,
            matchedIngredients: 19,
            totalIngredients: 19,
            missingIngredients: [],
            calculatedAt: Date(),
            referenceBasis: nil
        )

        var bigos = makeMealRecipe(
            id: "bigos", name: "Vegan Sauerkraut Bigos", servings: 6, ingredients: []
        )
        bigos.nutrition = RecipeNutrition(
            caloriesPerServing: 3773.27191664666,
            carbohydratesPerServing: 340.8284707387981,
            fatPerServing: 241.1532402058488,
            proteinPerServing: 84.84835679689488,
            servings: 6,
            matchedIngredients: 27,
            totalIngredients: 27,
            missingIngredients: [],
            calculatedAt: Date(),
            referenceBasis: nil
        )

        let calendar = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 12, day: 23
        )))
        let entries = [
            makePlannedMeal(id: "cake-meal", recipeID: "cake", date: date, servings: 1, mealType: "breakfast"),
            makePlannedMeal(id: "bigos-meal", recipeID: "bigos", date: date, servings: 1, mealType: "lunch")
        ]
        let cakeReference = Firestore.firestore().collection("recipes").document("cake")
        let bigosReference = Firestore.firestore().collection("recipes").document("bigos")
        let cakeData = try Firestore.Encoder().encode(try XCTUnwrap(cake.nutrition))
        let bigosData = try Firestore.Encoder().encode(try XCTUnwrap(bigos.nutrition))
        cake.nutrition = try Firestore.Decoder().decode(RecipeNutrition.self, from: cakeData, in: cakeReference)
        bigos.nutrition = try Firestore.Decoder().decode(RecipeNutrition.self, from: bigosData, in: bigosReference)
        let summary = DailyNutritionSummaryModel.make(
            for: entries, recipesById: ["cake": cake, "bigos": bigos], target: nil
        )

        XCTAssertEqual(entries.map(\.plannedServings), [1, 1])
        XCTAssertEqual(summary.consumed.calories, 668.582890874353, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.protein, 15.405321996108459, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.carbohydrates, 62.167338782915614, accuracy: 0.000_001)
        XCTAssertEqual(summary.consumed.fat, 41.824519478299855, accuracy: 0.000_001)
        XCTAssertEqual(summary.skippedEntries, 0)
        XCTAssertEqual(cake.servings, 12)
        XCTAssertEqual(bigos.servings, 6)
        XCTAssertNil(cake.nutrition?.referenceBasis)
        XCTAssertNil(bigos.nutrition?.referenceBasis)
    }

    func testNewMealAssignmentsDefaultToOneRegardlessOfYieldAndCategory() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let categories = ["breakfast", "lunch", "dinner", "snack"]
        for yield in [2, 4, 6, 8] {
            let recipe = makeMealRecipe(
                id: "recipe-\(yield)", name: "Soup", servings: yield,
                ingredients: [Ingredient(name: "carrot", quantity: 400, unit: "g")]
            )
            let original = recipe
            for category in categories {
                let first = try MealPlannerManager.makeEntry(
                    recipe: recipe, userID: "test-user", date: date, mealType: category
                )
                let second = try MealPlannerManager.makeEntry(
                    recipe: recipe, userID: "test-user", date: date, mealType: category
                )
                XCTAssertEqual(first.plannedServings, 1)
                XCTAssertEqual(second.plannedServings, 1)
                XCTAssertNil(first.id)
                XCTAssertNil(second.id)
                XCTAssertEqual(first.mealType, category)
            }
            XCTAssertEqual(recipe.servings, original.servings)
            XCTAssertEqual(recipe.ingredients, original.ingredients)
            XCTAssertEqual(recipe.nutrition, original.nutrition)
        }
    }

    @MainActor
    func testPlannedServingsScaleStoredPerServingNutritionAndRoundTrip() throws {
        let total = NutritionValues(calories: 1200, carbohydrates: 160, fat: 40, protein: 80)
        let nutrition = NutritionCalculationResult(
            perServing: total.scaled(by: 0.25), servings: 4,
            matchedIngredients: 1, totalIngredients: 1, missingIngredients: []
        ).toStoredNutrition()
        var recipe = makeMealRecipe(
            id: "recipe", name: "Soup", servings: 4,
            ingredients: [Ingredient(name: "carrot", quantity: 400, unit: "g")]
        )
        recipe.nutrition = nutrition
        var entry = try MealPlannerManager.makeEntry(
            recipe: recipe, userID: "test-user", date: Date(), mealType: "lunch"
        )
        var consumed = ConsumedNutritionTotals.zero
        consumed.add(nutrition: nutrition, servings: entry.plannedServings, recipeYield: recipe.servings)
        XCTAssertEqual(consumed.calories, 300, accuracy: 0.000_001)
        XCTAssertEqual(consumed.carbohydrates, 40, accuracy: 0.000_001)
        XCTAssertEqual(consumed.fat, 10, accuracy: 0.000_001)
        XCTAssertEqual(consumed.protein, 20, accuracy: 0.000_001)

        let reference = Firestore.firestore().collection("users").document("test-user")
            .collection("mealPlan").document("test-meal")
        let data = try Firestore.Encoder().encode(entry)
        let restored = try Firestore.Decoder().decode(MealPlanEntry.self, from: data, in: reference)
        XCTAssertEqual(restored.id, "test-meal")
        XCTAssertEqual(restored.plannedServings, 1)

        entry.plannedServings = 2
        let editedData = try Firestore.Encoder().encode(entry)
        let edited = try Firestore.Decoder().decode(MealPlanEntry.self, from: editedData, in: reference)
        consumed = .zero
        consumed.add(nutrition: nutrition, servings: edited.plannedServings, recipeYield: recipe.servings)
        XCTAssertEqual(edited.plannedServings, 2)
        XCTAssertEqual(consumed.calories, 600, accuracy: 0.000_001)
        XCTAssertEqual(consumed.protein, 40, accuracy: 0.000_001)
        XCTAssertEqual(recipe.servings, 4)
        XCTAssertEqual(recipe.ingredients.first?.quantity, 400)
        XCTAssertEqual(recipe.nutrition, nutrition)
    }

    func testMealPlanEntryValidationAndIndependentEditValues() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var first = makePlannedMeal(id: "one", recipeID: "recipe-a", date: date, servings: 2)
        let second = makePlannedMeal(id: "two", recipeID: "recipe-a", date: date, servings: 1)
        try MealPlannerManager.validate(entry: first, authenticatedUserID: "test-user")
        try MealPlannerManager.validate(entry: second, authenticatedUserID: "test-user")

        first.date = date.addingTimeInterval(86_400)
        first.mealType = "dinner"
        first.plannedServings = 4

        XCTAssertEqual(first.id, "one")
        XCTAssertEqual(first.plannedServings, 4)
        XCTAssertEqual(second.plannedServings, 1)
        XCTAssertEqual(second.date, date)
        XCTAssertThrowsError(try MealPlannerManager.validate(entry: first, authenticatedUserID: "another-user"))
        first.plannedServings = 0
        XCTAssertThrowsError(try MealPlannerManager.validate(entry: first, authenticatedUserID: "test-user"))
    }

    func testMealAssignmentDraftKeepsRecipeDateCategoryAndServingsIndependent() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let selectedDate = try fixedLocalTime(
            on: fixedDate(2026, 11, 12, calendar: calendar),
            hour: 18,
            minute: 45,
            calendar: calendar
        )
        let recipe = makeMealRecipe(id: "saved-recipe-42", name: "Apple soup", servings: 6, ingredients: [])

        let entry = try MealPlannerManager.makeEntry(
            recipe: recipe,
            userID: "test-user",
            date: selectedDate,
            mealType: "dinner",
            plannedServings: 3,
            calendar: calendar
        )

        XCTAssertNil(entry.id, "The Firestore document receives its own unique ID when saved.")
        XCTAssertEqual(entry.userId, "test-user")
        XCTAssertEqual(entry.recipeId, "saved-recipe-42")
        XCTAssertEqual(entry.recipeName, "Apple soup")
        XCTAssertEqual(entry.mealType, "dinner")
        XCTAssertEqual(entry.plannedServings, 3)
        XCTAssertEqual(entry.date, calendar.startOfDay(for: selectedDate))
        XCTAssertEqual(recipe.servings, 6, "Planning servings must not mutate the saved recipe.")

        XCTAssertThrowsError(try MealPlannerManager.makeEntry(
            recipe: recipe,
            userID: "another-user",
            date: selectedDate,
            mealType: "dinner",
            plannedServings: 3,
            calendar: calendar
        ))
        XCTAssertThrowsError(try MealPlannerManager.makeEntry(
            recipe: recipe,
            userID: "test-user",
            date: selectedDate,
            mealType: "dinner",
            plannedServings: 0,
            calendar: calendar
        ))
        XCTAssertThrowsError(try MealPlannerManager.makeEntry(
            recipe: recipe,
            userID: "test-user",
            date: selectedDate,
            mealType: "brunch",
            plannedServings: 3,
            calendar: calendar
        ))
    }

    func testCalendarDateAccessibilityIdentifierUsesSelectedLocalDay() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let selectedDate = try fixedLocalTime(
            on: fixedDate(2026, 11, 12, calendar: calendar),
            hour: 23,
            minute: 55,
            calendar: calendar
        )

        XCTAssertEqual(
            MealPlanningCalendar.accessibilityIdentifier(for: selectedDate, calendar: calendar),
            "mealPlanner.day.2026-11-12"
        )
    }

    // MARK: - Shopping List Ingredient Aggregation Tests

    func testShoppingListCombinesNameFormattingAndAddsGramAmounts() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipes = [
            makeMealRecipe(id: "a", name: "Recipe A", servings: 2, ingredients: [Ingredient(name: " Flour ", quantity: 200, unit: "g")]),
            makeMealRecipe(id: "b", name: "Recipe B", servings: 2, ingredients: [Ingredient(name: "flour", quantity: 300, unit: "grams")])
        ]
        let entries = [
            makePlannedMeal(id: "meal-a", recipeID: "a", date: date, servings: 2),
            makePlannedMeal(id: "meal-b", recipeID: "b", date: date, servings: 2)
        ]

        let items = ShoppingListGenerator.generate(from: entries, recipes: recipes)
        let flour = try XCTUnwrap(items.first { $0.name.localizedCaseInsensitiveContains("flour") })
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(flour.quantity, 500, accuracy: 0.000_001)
        XCTAssertEqual(flour.unit, "g")
        XCTAssertEqual(Set(flour.sourceRecipeIDs ?? []), ["a", "b"])
    }

    func testShoppingListNormalizesMassVolumeAndCountUnits() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipes = [
            makeMealRecipe(id: "a", name: "A", servings: 1, ingredients: [
                Ingredient(name: "flour", quantity: 500, unit: "g"),
                Ingredient(name: "milk", quantity: 250, unit: "ml"),
                Ingredient(name: "egg", quantity: 2, unit: "pieces")
            ]),
            makeMealRecipe(id: "b", name: "B", servings: 1, ingredients: [
                Ingredient(name: " FLOUR ", quantity: 0.5, unit: "kg"),
                Ingredient(name: "Milk", quantity: 0.5, unit: "l"),
                Ingredient(name: "egg", quantity: 3, unit: "pcs")
            ])
        ]
        let entries = ["a", "b"].enumerated().map {
            makePlannedMeal(id: "meal-\($0.offset)", recipeID: $0.element, date: date)
        }
        let items = ShoppingListGenerator.generate(from: entries, recipes: recipes)

        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "flour" }).quantity, 1_000, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "flour" }).unit, "g")
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "milk" }).quantity, 750, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "milk" }).unit, "ml")
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "egg" }).quantity, 5, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name.lowercased() == "egg" }).unit, "piece")
    }

    func testShoppingListKeepsDifferentIngredientsAndDimensionsSeparate() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipe = makeMealRecipe(id: "a", name: "A", servings: 1, ingredients: [
            Ingredient(name: "wheat flour", quantity: 200, unit: "g"),
            Ingredient(name: "almond flour", quantity: 100, unit: "g"),
            Ingredient(name: "milk", quantity: 200, unit: "g"),
            Ingredient(name: "milk", quantity: 100, unit: "ml"),
            Ingredient(name: "fresh basil", quantity: 4, unit: "g"),
            Ingredient(name: "dried basil", quantity: 2, unit: "g")
        ])

        let items = ShoppingListGenerator.generate(
            from: [makePlannedMeal(id: "meal", recipeID: "a", date: date)],
            recipes: [recipe]
        )
        XCTAssertEqual(items.count, 6)
        XCTAssertEqual(items.filter { $0.name == "milk" }.count, 2)
        XCTAssertEqual(items.filter { $0.name.contains("flour") }.count, 2)
    }

    func testShoppingListScalesPlannedServingsBeforeAggregationAcrossRecipes() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipes = [
            makeMealRecipe(id: "a", name: "A", servings: 2, ingredients: [Ingredient(name: "rice", quantity: 200, unit: "g")]),
            makeMealRecipe(id: "b", name: "B", servings: 4, ingredients: [Ingredient(name: "rice", quantity: 200, unit: "g")])
        ]
        let entries = [
            makePlannedMeal(id: "meal-a", recipeID: "a", date: date, servings: 4),
            makePlannedMeal(id: "meal-b", recipeID: "b", date: date, servings: 2)
        ]
        let rice = try XCTUnwrap(ShoppingListGenerator.generate(from: entries, recipes: recipes).first)
        XCTAssertEqual(rice.quantity, 500, accuracy: 0.000_001)
    }

    func testRepeatedRecipeAssignmentsAreCountedIndependently() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipe = makeMealRecipe(id: "a", name: "A", servings: 2, ingredients: [Ingredient(name: "oats", quantity: 100, unit: "g")])
        let entries = [
            makePlannedMeal(id: "meal-1", recipeID: "a", date: date, servings: 2),
            makePlannedMeal(id: "meal-2", recipeID: "a", date: date, servings: 4)
        ]
        let oats = try XCTUnwrap(ShoppingListGenerator.generate(from: entries, recipes: [recipe]).first)
        XCTAssertEqual(oats.quantity, 300, accuracy: 0.000_001)
        XCTAssertEqual(Set(oats.sourceMealEntryIDs ?? []), ["meal-1", "meal-2"])
    }

    func testShoppingListUsesSectionIngredientsWithoutDoubleCountingFlatCopy() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var recipe = makeMealRecipe(
            id: "sectioned",
            name: "Layered recipe",
            servings: 2,
            ingredients: [Ingredient(name: "flour", quantity: 200, unit: "g")]
        )
        recipe.sections = [
            RecipeSection(
                title: "Dough",
                ingredients: [
                    Ingredient(name: "flour", quantity: 200, unit: "g"),
                    Ingredient(name: "salt", quantity: 3, unit: "g")
                ],
                instructions: []
            )
        ]

        let items = ShoppingListGenerator.generate(
            from: [makePlannedMeal(id: "meal", recipeID: "sectioned", date: date, servings: 2)],
            recipes: [recipe]
        )
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name == "flour" }).quantity, 200, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(items.first { $0.name == "salt" }).quantity, 3, accuracy: 0.000_001)
    }

    func testShoppingListPreservesUnquantifiedInvalidAndUnscaledIngredients() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let recipes = [
            makeMealRecipe(id: "unknown-servings", name: "Legacy", servings: 0, ingredients: [Ingredient(name: "flour", quantity: 200, unit: "g")]),
            makeMealRecipe(id: "unknown-amount", name: "Taste", servings: 2, ingredients: [Ingredient(name: "salt", quantity: 0, unit: "to taste")]),
            makeMealRecipe(id: "invalid", name: "Invalid", servings: 2, ingredients: [Ingredient(name: "pepper", quantity: .nan, unit: "g")]),
            makeMealRecipe(id: "unitless", name: "Unitless", servings: 2, ingredients: [Ingredient(name: "spice", quantity: 3, unit: "")])
        ]
        let entries = recipes.map { recipe in
            makePlannedMeal(id: "meal-\(recipe.id!)", recipeID: recipe.id!, date: date, servings: 4)
        }
        let items = ShoppingListGenerator.generate(from: entries, recipes: recipes)

        let flour = try XCTUnwrap(items.first { $0.name == "flour" })
        XCTAssertEqual(flour.quantity, 200, accuracy: 0.000_001)
        XCTAssertNotNil(flour.quantityNote)
        XCTAssertEqual(items.first { $0.name == "salt" }?.unit, "to taste")
        XCTAssertEqual(items.first { $0.name == "pepper" }?.quantity, 0)
        let spice = try XCTUnwrap(items.first { $0.name == "spice" })
        XCTAssertEqual(spice.quantity, 6, accuracy: 0.000_001)
        XCTAssertTrue(spice.unit.isEmpty)
        XCTAssertNotNil(spice.generationKey)
    }

    func testShoppingListPeriodExcludesRecipesOutsideLocalDateRange() throws {
        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let monday = try fixedDate(2026, 10, 26, calendar: calendar)
        let nextMonday = try fixedDate(2026, 11, 2, calendar: calendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: monday, calendar: calendar))
        let recipes = [
            makeMealRecipe(id: "inside", name: "Inside", servings: 1, ingredients: [Ingredient(name: "pear", quantity: 2, unit: "piece")]),
            makeMealRecipe(id: "outside", name: "Outside", servings: 1, ingredients: [Ingredient(name: "plum", quantity: 3, unit: "piece")])
        ]
        let lastDayDate = try fixedLocalTime(on: range.lastDay(calendar: calendar), hour: 23, minute: 59, calendar: calendar)
        let lastDay = makePlannedMeal(id: "last", recipeID: "inside", date: lastDayDate)
        let outside = makePlannedMeal(id: "outside", recipeID: "outside", date: nextMonday)
        let items = ShoppingListGenerator.generate(from: [lastDay, outside], recipes: recipes, within: range, calendar: calendar)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "pear")
    }

    func testMealPlanPeriodGenerationIntegratesScalingAggregationAndRecipeRefresh() throws {
        let suiteName = "ShoppingListWorkflowTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let timezone = try XCTUnwrap(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        calendar.locale = Locale(identifier: "pl_PL")
        calendar.firstWeekday = 2

        let monday = try fixedDate(2026, 10, 26, calendar: calendar)
        let nextMonday = try fixedDate(2026, 11, 2, calendar: calendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .week, containing: monday, calendar: calendar))
        let firstRecipe = makeMealRecipe(
            id: "first",
            name: "Bread",
            servings: 2,
            ingredients: [Ingredient(name: "flour", quantity: 200, unit: "g")]
        )
        let secondRecipe = makeMealRecipe(
            id: "second",
            name: "Pancakes",
            servings: 5,
            ingredients: [Ingredient(name: " Flour ", quantity: 0.5, unit: "kg")]
        )
        let outsideRecipe = makeMealRecipe(
            id: "outside",
            name: "Soup",
            servings: 1,
            ingredients: [Ingredient(name: "salt", quantity: 10, unit: "g")]
        )
        let firstEntry = makePlannedMeal(id: "meal-first", recipeID: "first", date: monday, servings: 4)
        let secondEntry = makePlannedMeal(id: "meal-second", recipeID: "second", date: monday.addingTimeInterval(86_400), servings: 5)
        let outsideEntry = makePlannedMeal(id: "meal-outside", recipeID: "outside", date: nextMonday)
        let manager = ShoppingListManager(defaults: defaults, userID: "workflow-user")

        manager.regenerate(
            from: [firstEntry, secondEntry, outsideEntry],
            recipes: [firstRecipe, secondRecipe, outsideRecipe],
            within: range,
            calendar: calendar
        )
        var flour = try XCTUnwrap(manager.shoppingList.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == "flour" })
        XCTAssertEqual(flour.quantity, 900, accuracy: 0.000_001)
        XCTAssertEqual(flour.unit, "g")
        XCTAssertEqual(Set(flour.sourceMealEntryIDs ?? []), ["meal-first", "meal-second"])
        XCTAssertFalse(manager.shoppingList.contains(where: { $0.name == "salt" }))

        manager.toggleCompletion(flour)
        var updatedFirstRecipe = firstRecipe
        updatedFirstRecipe.ingredients = [Ingredient(name: "flour", quantity: 300, unit: "g")]
        manager.regenerate(
            from: [firstEntry, secondEntry, outsideEntry],
            recipes: [updatedFirstRecipe, secondRecipe, outsideRecipe],
            within: range,
            calendar: calendar
        )
        flour = try XCTUnwrap(manager.shoppingList.first { $0.name.lowercased() == "flour" })
        XCTAssertEqual(flour.quantity, 1_100, accuracy: 0.000_001)
        XCTAssertTrue(flour.isCompleted)

        var movedSecondEntry = secondEntry
        movedSecondEntry.date = nextMonday
        manager.regenerate(
            from: [firstEntry, movedSecondEntry, outsideEntry],
            recipes: [updatedFirstRecipe, secondRecipe, outsideRecipe],
            within: range,
            calendar: calendar
        )
        flour = try XCTUnwrap(manager.shoppingList.first { $0.name.lowercased() == "flour" })
        XCTAssertEqual(flour.quantity, 600, accuracy: 0.000_001)
        XCTAssertEqual(Set(flour.sourceMealEntryIDs ?? []), ["meal-first"])
        XCTAssertFalse(manager.shoppingList.contains(where: { $0.name == "salt" }))
    }

    func testShoppingListReconciliationPreservesEditsPurchaseCustomAndRemoval() throws {
        let suiteName = "ShoppingListTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let day = try fixedDate(2026, 10, 30, calendar: calendar)
        let range = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .day, containing: day, calendar: calendar))
        let recipe = makeMealRecipe(id: "recipe", name: "Soup", servings: 2, ingredients: [
            Ingredient(name: "carrot", quantity: 200, unit: "g"),
            Ingredient(name: "salt", quantity: 2, unit: "g")
        ])
        let entry = makePlannedMeal(id: "meal", recipeID: "recipe", date: day, servings: 2)
        let manager = ShoppingListManager(defaults: defaults, userID: "user-a")
        manager.regenerate(from: [entry], recipes: [recipe], within: range, calendar: calendar)

        var carrot = try XCTUnwrap(manager.shoppingList.first { $0.name == "carrot" })
        carrot.name = "Carrot, edited"
        carrot.quantity = 250
        carrot.isManuallyEdited = true
        manager.updateItem(carrot)
        let salt = try XCTUnwrap(manager.shoppingList.first { $0.name == "salt" })
        manager.toggleCompletion(salt)
        manager.deleteItem(carrot)
        manager.addItem(ShoppingListItem(name: "Coffee", quantity: 1, unit: "bag", isManuallyAdded: true))

        manager.regenerate(from: [entry], recipes: [recipe], within: range, calendar: calendar)
        XCTAssertTrue(manager.shoppingList.contains(where: { $0.isExcludedFromGeneration && $0.name == "Carrot, edited" }))
        XCTAssertTrue(manager.shoppingList.contains(where: { $0.name == "Coffee" && $0.isManuallyAdded }))
        XCTAssertTrue(manager.shoppingList.contains(where: { $0.name == "salt" && $0.isCompleted }))
        XCTAssertFalse(manager.shoppingList.contains(where: { $0.name == "carrot" && !$0.isExcludedFromGeneration }))

        let restored = ShoppingListManager(defaults: defaults, userID: "user-a")
        XCTAssertEqual(restored.shoppingList, manager.shoppingList)
        let otherUser = ShoppingListManager(defaults: defaults, userID: "user-b")
        XCTAssertTrue(otherUser.shoppingList.isEmpty)
    }

    func testShoppingListChangesPeriodWithoutReintroducingCustomItems() throws {
        let suiteName = "ShoppingListPeriodTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let calendar = waterTestCalendar(timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let firstDay = try fixedDate(2026, 10, 30, calendar: calendar)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: firstDay)!
        let dayRange = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .day, containing: firstDay, calendar: calendar))
        let nextRange = try XCTUnwrap(MealPlanningCalendar.dateRange(for: .day, containing: nextDay, calendar: calendar))
        let recipe = makeMealRecipe(id: "recipe", name: "Pasta", servings: 1, ingredients: [Ingredient(name: "pasta", quantity: 100, unit: "g")])
        let entry = makePlannedMeal(id: "meal", recipeID: "recipe", date: firstDay)
        let manager = ShoppingListManager(defaults: defaults, userID: "user")
        manager.regenerate(from: [entry], recipes: [recipe], within: dayRange, calendar: calendar)
        manager.deleteItem(try XCTUnwrap(manager.shoppingList.first { $0.name == "pasta" }))
        manager.addItem(ShoppingListItem(name: "Tea", quantity: 0, unit: "", isManuallyAdded: true))

        manager.regenerate(from: [entry], recipes: [recipe], within: nextRange, calendar: calendar)
        XCTAssertFalse(manager.shoppingList.contains(where: { $0.name == "pasta" }))
        XCTAssertTrue(manager.shoppingList.contains(where: { $0.name == "Tea" }))
        XCTAssertFalse(manager.shoppingList.contains(where: \.isExcludedFromGeneration))
    }

    func testLegacyShoppingListItemsDecodeWithNewOptionalMetadata() throws {
        let json = """
        [{"id":"00000000-0000-0000-0000-000000000001","name":"Old item","quantity":2,"unit":"piece","isCompleted":true,"isManuallyAdded":false,"recipeSources":["Old recipe"]}]
        """.data(using: .utf8)!
        let item = try XCTUnwrap(JSONDecoder().decode([ShoppingListItem].self, from: json).first)
        XCTAssertEqual(item.name, "Old item")
        XCTAssertTrue(item.isCompleted)
        XCTAssertFalse(item.isManuallyEdited)
        XCTAssertFalse(item.isExcludedFromGeneration)
        XCTAssertNil(item.generationKey)
    }

    private func makeMealRecipe(id: String, name: String, servings: Int, ingredients: [Ingredient]) -> Recipe {
        Recipe(
            id: id,
            userId: "test-user",
            name: name,
            category: "BASICS",
            preparationTimeMinutes: 10,
            servings: servings,
            ingredients: ingredients,
            instructions: []
        )
    }

    private func makePlannedMeal(
        id: String,
        recipeID: String,
        date: Date,
        servings: Int = 1,
        mealType: String = "breakfast"
    ) -> MealPlanEntry {
        var entry = MealPlanEntry(
            userId: "test-user",
            date: date,
            mealType: mealType,
            recipeId: recipeID,
            recipeName: recipeID,
            plannedServings: servings
        )
        entry.id = id
        entry.date = date
        return entry
    }

    private func fixedDate(_ year: Int, _ month: Int, _ day: Int, calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    private func fixedLocalTime(on date: Date, hour: Int, minute: Int, calendar: Calendar) throws -> Date {
        var components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        return try XCTUnwrap(calendar.date(from: components))
    }

    private func makeRecipe(id: String, userId: String) -> Recipe {
        Recipe(
            id: id,
            userId: userId,
            name: "Test recipe",
            category: "BASICS",
            preparationTimeMinutes: 10,
            servings: 1,
            ingredients: [],
            instructions: []
        )
    }

    private func makeWaterRecord(
        documentID: String,
        entries: [WaterEntry],
        targetDate: Date? = nil,
        targetMl: Double? = nil,
        targetRecordedAt: Date? = nil
    ) -> WaterRecord {
        var record = WaterRecord.empty(userId: "water-test-user")
        record.id = documentID
        record.entries = entries
        record.dailyTargetDate = targetDate
        record.dailyTargetMl = targetMl
        record.dailyTargetMethod = targetMl == nil ? nil : "test_snapshot"
        record.dailyTargetRecordedAt = targetRecordedAt
        return record
    }

    private func waterTestCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func waterTestDate(_ value: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        let date = formatter.date(from: value)
        return try XCTUnwrap(date, "Invalid fixed water-tracker test date: \(value)")
    }

    private func makeProfile(
        age: Int,
        sex: String,
        activity: String,
        weight: Double,
        height: Double
    ) -> UserProfile {
        UserProfile(
            userId: "health-test",
            firstName: "Test",
            lastName: "User",
            dateOfBirth: Calendar.current.date(byAdding: .year, value: -age, to: Date())!,
            weight: weight,
            height: height,
            gender: sex,
            activityLevel: activity,
            selectedDiets: [],
            weightGoal: "maintain",
            canUseGeneralEstimates: true,
            ageEligibilityConfirmedAt: Date(),
            healthDataConsentAt: Date(),
            privacyPolicyVersion: LegalLinks.privacyPolicyVersion
        )
    }
}
