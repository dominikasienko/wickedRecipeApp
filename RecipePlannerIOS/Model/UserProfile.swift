//
//  UserProfile.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 15/11/2025.
//

import FirebaseFirestore
import Foundation
import SwiftUI

struct UserProfile: Codable, Identifiable {
    @DocumentID var id: String?
    
    let userId: String
    
    var firstName: String
    var lastName: String
    var dateOfBirth: Date
    var weight: Double
    /// Optional clinician- or dietitian-provided reference weight for the fluid estimate.
    var referenceWeightKg: Double? = nil
    var height: Double
    var gender: String
    var activityLevel: String
    var selectedDiets: [String]
    var weightGoal: String? = nil
    var profileImageURL: String?
    var canUseGeneralEstimates: Bool? = nil
    var ageEligibilityConfirmedAt: Date? = nil
    var healthDataConsentAt: Date? = nil
    var privacyPolicyVersion: String? = nil
    var healthConsentRevision: Int? = nil
    var healthConsentWithdrawnAt: Date? = nil
    var healthCleanupPending: Bool? = nil
    var profileWriteRevision: Int? = nil
    var accountAgeConfirmedAt: Date? = nil
    
// MARK: - CodingKeys do Mapowania Firestore
    enum CodingKeys: String, CodingKey {
        case userId = "uid"
        case firstName, lastName, dateOfBirth, weight, referenceWeightKg, height, gender, activityLevel, selectedDiets, weightGoal, profileImageURL
        case canUseGeneralEstimates
        case ageEligibilityConfirmedAt, healthDataConsentAt, privacyPolicyVersion
        case healthConsentRevision, healthConsentWithdrawnAt, healthCleanupPending, profileWriteRevision, accountAgeConfirmedAt
    }

    static func empty(userId: String) -> UserProfile {
        UserProfile(
            userId: userId,
            firstName: "New",
            lastName: "User",
            dateOfBirth: Date(),
            weight: 70.0,
            height: 175.0,
            gender: "other",
            activityLevel: "",
            selectedDiets: [],
            weightGoal: nil,
            canUseGeneralEstimates: false
        )
    }
    
    func clearingLocalHealthData() -> UserProfile {
        var profile = self
        profile.dateOfBirth = .distantPast
        profile.weight = 0
        profile.height = 0
        profile.referenceWeightKg = nil
        profile.gender = "other"
        profile.activityLevel = ""
        profile.selectedDiets = []
        profile.weightGoal = nil
        profile.canUseGeneralEstimates = nil
        profile.ageEligibilityConfirmedAt = nil
        profile.healthDataConsentAt = nil
        return profile
    }

    var age: Int {
        AgeEligibility.age(on: dateOfBirth)
    }

    var localizedGender: LocalizedStringKey {
        AppOptionCatalog.localizedTitle(for: gender, in: AppOptionCatalog.genders)
    }

    var localizedActivityLevel: LocalizedStringKey {
        AppOptionCatalog.localizedTitle(for: activityLevel, in: AppOptionCatalog.activityLevels)
    }

    var localizedWeightGoal: LocalizedStringKey {
        guard let weightGoal, !weightGoal.isEmpty else { return AppLocalization.key("Not set") }
        return AppOptionCatalog.localizedTitle(for: weightGoal, in: AppOptionCatalog.weightGoals)
    }

    var dietLocalizationKeys: [String] {
        selectedDiets.map {
            AppOptionCatalog.localizationKey(for: $0, in: AppOptionCatalog.dietOptions) ?? $0
        }
    }

    func canonicalizedForStorage() -> UserProfile {
        var profile = self
        profile.gender = AppOptionCatalog.canonicalValue(for: gender, in: AppOptionCatalog.genders)
        profile.activityLevel = AppOptionCatalog.canonicalValue(for: activityLevel, in: AppOptionCatalog.activityLevels)
        profile.selectedDiets = selectedDiets.map {
            AppOptionCatalog.canonicalValue(for: $0, in: AppOptionCatalog.dietOptions)
        }
        profile.weightGoal = weightGoal.map {
            AppOptionCatalog.canonicalValue(for: $0, in: AppOptionCatalog.weightGoals)
        }
        return profile
    }
    
    var hasAccountAgeConfirmation: Bool {
        accountAgeConfirmedAt != nil || ageEligibilityConfirmedAt != nil
    }

    var hasEnteredHealthProfile: Bool {
        AgeEligibility.isEligible(dateOfBirth: dateOfBirth)
            && HydrationCalculationService.supportedWeightRangeKg.contains(weight)
            && HydrationCalculationService.supportedHeightRangeCm.contains(height)
    }

    var isHealthProfileComplete: Bool {
        let hasValidWeight = HydrationCalculationService.supportedWeightRangeKg.contains(weight)
        let hasValidHeight = HydrationCalculationService.supportedHeightRangeCm.contains(height)
        let hasValidAge = (AgeEligibility.minimumAge...AgeEligibility.maximumAge).contains(age)
        let hasSupportedSex = resolvedSexCategory != nil
        let hasActivity = resolvedActivityCategory != nil

        return hasCurrentHealthConsent
            && canUseGeneralEstimates == true
            && hasValidWeight
            && hasValidHeight
            && hasValidAge
            && hasSupportedSex
            && hasActivity
    }

    var hasCurrentHealthConsent: Bool {
        healthConsentWithdrawnAt == nil && healthCleanupPending != true
            && ageEligibilityConfirmedAt != nil
            && healthDataConsentAt != nil
            && privacyPolicyVersion == LegalLinks.privacyPolicyVersion
    }
    
    private var resolvedActivityCategory: String? {
        let category = AppOptionCatalog.canonicalValue(for: activityLevel, in: AppOptionCatalog.activityLevels)
        return ["inactive", "lowActive", "active", "veryActive"].contains(category) ? category : nil
    }

    private var resolvedSexCategory: String? {
        let category = AppOptionCatalog.canonicalValue(for: gender, in: AppOptionCatalog.genders)
        return ["man", "woman"].contains(category) ? category : nil
    }

    /// NASEM 2023 Estimated Energy Requirement for weight maintenance.
    /// The equations use age in years, weight in kg, height in cm, and a
    /// population-level PAL category; they are not a weight-loss prescription.
    func calculateEstimatedEnergyRequirementKcal() -> Double? {
        guard isHealthProfileComplete,
              let sex = resolvedSexCategory,
              let activity = resolvedActivityCategory else { return nil }

        let a = Double(age)
        let h = height
        let w = weight
        let estimate: Double

        if age < 19 {
            switch (sex, activity) {
            case ("man", "inactive"):
                estimate = -447.51 + 3.68 * a + 13.01 * h + 13.15 * w + 20
            case ("man", "lowActive"):
                estimate = 19.12 + 3.68 * a + 8.62 * h + 20.28 * w + 20
            case ("man", "active"):
                estimate = -388.19 + 3.68 * a + 12.66 * h + 20.46 * w + 20
            case ("man", "veryActive"):
                estimate = -671.75 + 3.68 * a + 15.38 * h + 23.25 * w + 20
            case ("woman", "inactive"):
                estimate = 55.59 - 22.25 * a + 8.43 * h + 17.07 * w + 20
            case ("woman", "lowActive"):
                estimate = -297.54 - 22.25 * a + 12.77 * h + 14.73 * w + 20
            case ("woman", "active"):
                estimate = -189.55 - 22.25 * a + 11.74 * h + 18.34 * w + 20
            case ("woman", "veryActive"):
                estimate = -709.59 - 22.25 * a + 18.22 * h + 14.25 * w + 20
            default:
                return nil
            }
        } else {
            switch (sex, activity) {
            case ("man", "inactive"):
                estimate = 753.07 - 10.83 * a + 6.50 * h + 14.10 * w
            case ("man", "lowActive"):
                estimate = 581.47 - 10.83 * a + 8.30 * h + 14.94 * w
            case ("man", "active"):
                estimate = 1004.82 - 10.83 * a + 6.52 * h + 15.91 * w
            case ("man", "veryActive"):
                estimate = -517.88 - 10.83 * a + 15.61 * h + 19.11 * w
            case ("woman", "inactive"):
                estimate = 584.90 - 7.01 * a + 5.72 * h + 11.71 * w
            case ("woman", "lowActive"):
                estimate = 575.77 - 7.01 * a + 6.60 * h + 12.14 * w
            case ("woman", "active"):
                estimate = 710.25 - 7.01 * a + 6.54 * h + 12.34 * w
            case ("woman", "veryActive"):
                estimate = 511.83 - 7.01 * a + 9.07 * h + 12.56 * w
            default:
                return nil
            }
        }

        guard estimate.isFinite, estimate > 0 else { return nil }
        return estimate
    }

    func hydrationAssessment(lifeStage: HydrationLifeStage = .standard) -> HydrationAssessment? {
        let referenceSex: HydrationReferenceSex?
        switch resolvedSexCategory {
        case "woman": referenceSex = .female
        case "man": referenceSex = .male
        default: referenceSex = nil
        }

        return HydrationCalculationService.assess(
            HydrationProfileInput(
                age: age,
                referenceSex: referenceSex,
                currentWeightKg: weight,
                heightCm: height,
                providedReferenceWeightKg: referenceWeightKg,
                lifeStage: lifeStage,
                isEligibleForGeneralEstimates: hasCurrentHealthConsent && canUseGeneralEstimates == true
            )
        )
    }

    /// Initial planning estimate for eligible adults. Maintenance EER is unchanged.
    /// NHS adult guidance suggests about 600 kcal less for adults with overweight
    /// and 300–500 kcal more for gradual gain. These are starting estimates, not
    /// predictions of weight change. Restrict automated advice to a conservative
    /// population and leave low-energy plans to clinical services.
    func goalEnergyTargetKcal() -> Double? {
        guard let maintenance = calculateEstimatedEnergyRequirementKcal(),
              let goal = weightGoal.map({ AppOptionCatalog.canonicalValue(for: $0, in: AppOptionCatalog.weightGoals) }) else { return nil }
        if goal == "maintain" { return maintenance }
        guard (19...64).contains(age) else { return nil }
        let bmi = weight / pow(height / 100, 2)
        switch goal {
        case "lose":
            let target = maintenance - 600
            return bmi >= 25 && target > 1_200 ? target : nil
        case "gain":
            return (18.5..<25).contains(bmi) ? maintenance + 300 : nil
        default:
            return nil
        }
    }

    /// Dietary preferences affect food-source guidance, not physiological EER
    /// or AMDR. Multiple selections are combined by union in a stable order.
    var dietaryGuidance: [DietaryGuidance] {
        let diets = Set(selectedDiets.map { AppOptionCatalog.canonicalValue(for: $0, in: AppOptionCatalog.dietOptions) })
        var guidance: [DietaryGuidance] = []
        if diets.contains("vegan") {
            guidance.append(.vegan)
        } else if diets.contains("vegetarian") {
            guidance.append(.vegetarian)
        }
        if diets.contains("glutenFree") { guidance.append(.glutenFree) }
        if diets.contains("highProtein") && diets.contains("lowProtein") {
            guidance.append(.conflictingProtein)
        } else if diets.contains("highProtein") || diets.contains("lowProtein") {
            guidance.append(.proteinPreference)
        }
        if diets.contains("highFiber") { guidance.append(.fiber) }
        if diets.contains("easyDigest") { guidance.append(.digestibility) }
        return guidance
    }

    enum DietaryGuidance: String {
        case vegan, vegetarian, glutenFree, conflictingProtein, proteinPreference, fiber, digestibility

        var message: LocalizedStringKey {
            switch self {
            case .vegan: return AppLocalization.key("Vegan diets need reliable vitamin B12 sources. Check calcium, iodine, iron, vitamin D and selenium intake too.")
            case .vegetarian: return AppLocalization.key("Vegetarian diets may need extra attention to iron and vitamin B12 sources.")
            case .glutenFree: return AppLocalization.key("When avoiding gluten, check iron, folate and B vitamin sources. Gluten-free labels do not establish nutritional adequacy.")
            case .conflictingProtein: return AppLocalization.key("High and low protein preferences conflict. Choose one to clarify your preference; standard ranges are shown.")
            case .proteinPreference: return AppLocalization.key("Protein preferences alone do not establish a clinical protein target. Standard ranges are shown.")
            case .fiber: return AppLocalization.key("For a high-fiber pattern, increase fiber gradually and drink adequate fluids.")
            case .digestibility: return AppLocalization.key("Digestibility depends on individual tolerance. This preference does not change nutrient requirements.")
            }
        }
    }

    struct NutrientRange {
        let lowerGrams: Double
        let upperGrams: Double
    }

    struct Macros {
        let proteinG: NutrientRange
        let fatG: NutrientRange
        let carbsG: NutrientRange
        let totalCalories: Int
    }

    func calculateMacrosIfProfileComplete() -> Macros? {
        guard let energy = goalEnergyTargetKcal() ?? calculateEstimatedEnergyRequirementKcal() else { return nil }

        let proteinPercent = age < 19 ? (10.0...30.0) : (10.0...35.0)
        let fatPercent = age < 19 ? (25.0...35.0) : (20.0...35.0)
        let carbohydratePercent = 45.0...65.0

        func grams(_ percentage: Double, caloriesPerGram: Double) -> Double {
            energy * percentage / 100 / caloriesPerGram
        }

        return Macros(
            proteinG: NutrientRange(
                lowerGrams: grams(proteinPercent.lowerBound, caloriesPerGram: 4),
                upperGrams: grams(proteinPercent.upperBound, caloriesPerGram: 4)
            ),
            fatG: NutrientRange(
                lowerGrams: grams(fatPercent.lowerBound, caloriesPerGram: 9),
                upperGrams: grams(fatPercent.upperBound, caloriesPerGram: 9)
            ),
            carbsG: NutrientRange(
                lowerGrams: grams(carbohydratePercent.lowerBound, caloriesPerGram: 4),
                upperGrams: grams(carbohydratePercent.upperBound, caloriesPerGram: 4)
            ),
            totalCalories: Int(energy.rounded())
        )
    }
}

enum ProfileImageEditState: Equatable {
    case unchanged
    case replacement
    case removal

    func applying(to profile: UserProfile, replacementURL: String? = nil) -> UserProfile? {
        var updatedProfile = profile
        switch self {
        case .unchanged:
            return updatedProfile
        case .replacement:
            guard let replacementURL, !replacementURL.isEmpty else { return nil }
            updatedProfile.profileImageURL = replacementURL
        case .removal:
            updatedProfile.profileImageURL = nil
        }
        return updatedProfile
    }
}

// A withdrawn profile deliberately omits health fields in Firestore. Sentinel
// values are never eligible for estimates and are never written back.
extension UserProfile {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(String.self, forKey: .userId)
        firstName = try c.decode(String.self, forKey: .firstName)
        lastName = try c.decode(String.self, forKey: .lastName)
        ageEligibilityConfirmedAt = try c.decodeIfPresent(Date.self, forKey: .ageEligibilityConfirmedAt)
        healthDataConsentAt = try c.decodeIfPresent(Date.self, forKey: .healthDataConsentAt)
        privacyPolicyVersion = try c.decodeIfPresent(String.self, forKey: .privacyPolicyVersion)
        healthConsentRevision = try c.decodeIfPresent(Int.self, forKey: .healthConsentRevision)
        healthConsentWithdrawnAt = try c.decodeIfPresent(Date.self, forKey: .healthConsentWithdrawnAt)
        healthCleanupPending = try c.decodeIfPresent(Bool.self, forKey: .healthCleanupPending)
        let permitted = ageEligibilityConfirmedAt != nil && healthDataConsentAt != nil
            && privacyPolicyVersion == LegalLinks.privacyPolicyVersion
            && healthConsentWithdrawnAt == nil && healthCleanupPending != true
        dateOfBirth = permitted ? (try c.decodeIfPresent(Date.self, forKey: .dateOfBirth) ?? .distantPast) : .distantPast
        weight = permitted ? (try c.decodeIfPresent(Double.self, forKey: .weight) ?? 0) : 0
        height = permitted ? (try c.decodeIfPresent(Double.self, forKey: .height) ?? 0) : 0
        referenceWeightKg = permitted ? try c.decodeIfPresent(Double.self, forKey: .referenceWeightKg) : nil
        gender = permitted ? (try c.decodeIfPresent(String.self, forKey: .gender) ?? "other") : "other"
        activityLevel = permitted ? (try c.decodeIfPresent(String.self, forKey: .activityLevel) ?? "") : ""
        selectedDiets = permitted ? (try c.decodeIfPresent([String].self, forKey: .selectedDiets) ?? []) : []
        weightGoal = permitted ? try c.decodeIfPresent(String.self, forKey: .weightGoal) : nil
        profileImageURL = try c.decodeIfPresent(String.self, forKey: .profileImageURL)
        canUseGeneralEstimates = permitted ? try c.decodeIfPresent(Bool.self, forKey: .canUseGeneralEstimates) : nil
        profileWriteRevision = try c.decodeIfPresent(Int.self, forKey: .profileWriteRevision)
        accountAgeConfirmedAt = try c.decodeIfPresent(Date.self, forKey: .accountAgeConfirmedAt)
    }
}
