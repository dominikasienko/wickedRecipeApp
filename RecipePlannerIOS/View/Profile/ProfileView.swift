//
//  ProfileView.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 17/11/2025.
//

import SwiftUI
import FirebaseAuth

struct ProfileView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthManager.self) private var authManager
    @Environment(ProfileManager.self) private var profileManager
    
    @State private var showingEditView = false
    
// MARK: - Profile Image Subview
    
    @ViewBuilder
    private func ProfileImage(url: String?) -> some View {
        Group {
            if let path = url, !path.isEmpty {
                AsyncImageView(urlString: path, maxPixelDimension: 384)
                    .scaledToFill()
            } else {
                Image(systemName: "person.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .frame(width: 120, height: 120)
        .clipShape(Circle())
        .overlay(
            Circle().stroke(Color.wickedGreen, lineWidth: 3)
        )
    }

// MARK: - View Body

    var body: some View {
        NavigationStack {
            ZStack {
                Color.darkBackground.ignoresSafeArea()
                
                WickedAmbientGlowLayer(pinkOpacity: 0.4, greenOpacity: 0.3)
                    .ignoresSafeArea()

                if let profile = profileManager.userProfile {
                    List {
                        VStack(spacing: 10) {
                            ProfileImage(url: profile.profileImageURL)
                                .padding(.bottom, 10)
                            
                            Text("\(profile.firstName) \(profile.lastName)")
                                .font(.title).bold()
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .minimumScaleFactor(0.82)
                                .multilineTextAlignment(.center)
                            
                            if let email = authManager.user?.email {
                                Text(email)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.gray)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .padding(.vertical, 20)
                        
                        if profile.hasCurrentHealthConsent && profile.hasEnteredHealthProfile {
                        Section("Personal and Health Data") {
                            DetailRow(title: AppLocalization.key("Date of Birth"), value: .date(profile.dateOfBirth), icon: "calendar")
                            DetailRow(
                                title: AppLocalization.key("Weight"),
                                value: .weight(profile.weight),
                                icon: "scalemass"
                            )
                            if let referenceWeight = profile.referenceWeightKg {
                                DetailRow(
                                    title: AppLocalization.key("Reference body weight"),
                                    value: .weight(referenceWeight),
                                    icon: "scalemass.fill"
                                )
                            }
                            DetailRow(title: AppLocalization.key("Height"), value: .height(profile.height), icon: "ruler")
                            DetailRow(
                                title: AppLocalization.key("Sex category for estimate"),
                                value: .localized(profile.localizedGender),
                                icon: AppOptionCatalog.canonicalValue(for: profile.gender, in: AppOptionCatalog.genders) == "man" ? "figure.stand" : "figure.stand.dress"
                            )
                            DetailRow(title: AppLocalization.key("Weight Goal"), value: .localized(profile.localizedWeightGoal), icon: "target")
                            
                            HStack {
                                Label(AppLocalization.key("Activity"), systemImage: "figure.walk")
                                Spacer()
                                Text(profile.localizedActivityLevel)
                                    .multilineTextAlignment(.trailing)
                                    .font(.subheadline)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.82)
                            }
                        }
                        .headerProminence(.increased)
                        .listRowBackground(Color.black.opacity(0.2))
                        .listRowSeparatorTint(Color.white.opacity(0.3))
                        .foregroundStyle(.white)
                        
                        Section("Selected Diets") {
                            if profile.selectedDiets.isEmpty {
                                Text("No diets selected")
                                    .foregroundStyle(Color.gray)
                            } else {
                                Text(profile.dietLocalizationKeys.map { key in
                                    AppLocalization.resolved(String.LocalizationValue(key), locale: locale)
                                }.joined(separator: ", "))
                            }
                        }
                        .headerProminence(.increased)
                        .listRowBackground(Color.black.opacity(0.2))
                        .listRowSeparatorTint(Color.white.opacity(0.3))
                        .foregroundStyle(.white)
                        
                        NutritionalGoalsSection(profile: profile)
                        } else if profile.hasCurrentHealthConsent {
                            Text(AppLocalization.key("Your profile needs review before health estimates can be used."))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(AppLocalization.key("You can enable health data processing in Settings. Your account remains active."))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .listStyle(.insetGrouped)
                    .wickedReadableWidth(820)

                } else {
                    ContentUnavailableView("Loading profile...", systemImage: "person.circle")
                }
            }
            .navigationTitle("My Profile")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingEditView = true
                    } label: {
                        Text("Edit")
                            .foregroundStyle(Color.wickedGreen)
                    }
                }
            }
            .sheet(isPresented: $showingEditView) {
                ProfileEditView(profile: profileManager.userProfile!)
            }
        }
    }
}

// MARK: - Helper Components

struct DetailRow: View {
    enum Value {
        case text(String)
        case localized(LocalizedStringKey)
        case date(Date)
        case weight(Double)
        case height(Double)
    }
    
    let title: LocalizedStringKey
    let value: Value
    let icon: String
    
    var body: some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            switch value {
            case .text(let string):
                Text(string)
            case .localized(let key):
                Text(key)
            case .date(let date):
                Text(date, style: .date)
            case .weight(let weight):
                HStack(spacing: 0) {
                    Text(weight, format: .number.precision(.fractionLength(1)))
                    Text(verbatim: " kg")
                }
            case .height(let height):
                HStack(spacing: 0) {
                    Text(height, format: .number.precision(.fractionLength(0)))
                    Text(verbatim: " cm")
                }
            }
        }
        .font(.subheadline)
    }
}

// MARK: Sekcja do wyświetlania kalorii i makroskładników
struct NutritionalGoalsSection: View {
    let profile: UserProfile
    
    var body: some View {
        Section(AppLocalization.key("Estimated energy and macro ranges")) {
            if let macros = profile.calculateMacrosIfProfileComplete() {
                HStack {
                    Text(profile.goalEnergyTargetKcal() != nil
                         ? AppLocalization.key("Goal-specific daily energy target")
                         : AppLocalization.key("Energy used for macro ranges"))
                        .font(.headline)
                        .foregroundStyle(Color.glindaPink)
                    Spacer()
                    Text("\(macros.totalCalories) kcal")
                        .font(.headline)
                        .bold()
                }
                
                VStack(spacing: 5) {
                    HStack {
                        Text("Protein")
                        Spacer()
                        Text("**\(Int(macros.proteinG.lowerGrams.rounded()))–\(Int(macros.proteinG.upperGrams.rounded())) g**")
                    }
                    HStack {
                        Text("Carbohydrates")
                        Spacer()
                        Text("**\(Int(macros.carbsG.lowerGrams.rounded()))–\(Int(macros.carbsG.upperGrams.rounded())) g**")
                    }
                    HStack {
                        Text("Fats")
                        Spacer()
                        Text("**\(Int(macros.fatG.lowerGrams.rounded()))–\(Int(macros.fatG.upperGrams.rounded())) g**")
                    }
                }
                .font(.subheadline)
                .padding(.top, 5)
                
                if let maintenance = profile.calculateEstimatedEnergyRequirementKcal() {
                    LabeledContent(AppLocalization.key("Estimated maintenance energy (EER)"), value: "\(Int(maintenance.rounded())) kcal")
                }
                if profile.goalEnergyTargetKcal() != nil {
                    Text(AppLocalization.key("Goal target is an initial estimate. Actual needs and weight changes vary."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(AppLocalization.key("No goal adjustment is available for this profile. Macro ranges use maintenance energy."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(profile.dietaryGuidance, id: \.self) { guidance in
                    Text(guidance.message).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(AppLocalization.key("No energy estimate is available. Check your measurements, sex category, activity category, age, and general-estimate eligibility."))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }

            if let assessment = profile.hydrationAssessment() {
                if let estimate = assessment.dailyFluidEstimate {
                    HStack {
                        Text(AppLocalization.key("Approximate minimum fluid estimate (NCEŻ, 30 ml/kg)"))
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int((estimate.estimatedMlPerDay / 100).rounded() * 100)) ml")
                            .bold()
                    }
                    .padding(.top, 4)
                    HStack {
                        Text(estimate.weightSource == .currentBodyWeight
                             ? AppLocalization.key("Weight used")
                             : AppLocalization.key("Reference weight advised by a specialist"))
                            .font(.caption)
                        Spacer()
                        Text(estimate.weightKgUsed, format: .number.precision(.fractionLength(1)))
                            .font(.caption)
                        Text(verbatim: " kg")
                            .font(.caption)
                    }
                    .foregroundStyle(.white.opacity(0.72))
                } else if assessment.fluidEstimateUnavailableReason == .referenceWeightRequiredForBMI25OrHigher {
                    Text(AppLocalization.key("At BMI 25 or higher, this estimate needs an appropriate reference weight advised by a clinician or dietitian. No weight-based estimate is shown without it."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                } else if assessment.fluidEstimateUnavailableReason == .adultEstimateOnly {
                    Text(AppLocalization.key("The NCEŻ 30 ml/kg estimate is shown only for adults. The EFSA reference is a separate population value."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                } else if assessment.fluidEstimateUnavailableReason == .validReferenceWeightRequired {
                    Text(AppLocalization.key("The reference weight must be valid and lower than current weight. Update or clear it in Edit Profile."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                } else if assessment.fluidEstimateUnavailableReason == .validHeightAndWeightRequired {
                    Text(AppLocalization.key("A valid current weight and height are needed for the body-weight estimate."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }

                if let waterReference = assessment.efsaReference?.totalWaterMlPerDay {
                    HStack {
                        Text(AppLocalization.key("EFSA total-water reference (includes food)"))
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int(waterReference)) ml")
                            .bold()
                    }
                    .padding(.top, 4)
                }
            } else {
                Text(AppLocalization.key("No general water reference is available for this profile."))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }

            DisclosureGroup(AppLocalization.key("Calculation method and limitations")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(AppLocalization.key("Energy uses the 2023 NASEM Estimated Energy Requirement equations. They estimate maintenance needs from age, height, weight, sex category, and overall activity; individual error is expected."))
                    Text(AppLocalization.key("The NASEM equations were developed for U.S. and Canadian populations and have not been calibrated specifically for Polish users. Activity categories describe the whole day, not workout count."))
                    Text(AppLocalization.key("Macro ranges use age-based percentages. Gram amounts follow the displayed energy target. Diet preferences do not change these percentages."))
                    Link(AppLocalization.key("NASEM 2023 energy equations"), destination: URL(string: "https://www.nationalacademies.org/read/26818/chapter/7")!)
                    Link(AppLocalization.key("National Academies macronutrient ranges"), destination: URL(string: "https://www.nationalacademies.org/read/27957/chapter/5")!)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 8)
            }

            DisclosureGroup(AppLocalization.key("How is your daily fluid estimate calculated?")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(AppLocalization.key("The NCEŻ method is a practical lower fluid estimate: body weight in kilograms × 30 ml. It is not an EFSA formula or a precise individual requirement."))
                    Text(AppLocalization.key("The estimate uses current weight when BMI is below 25. At BMI 25 or higher, it uses only a reference weight entered by you after clinical guidance; otherwise no body-weight estimate is shown."))
                    Text(AppLocalization.key("EFSA provides a separate population reference for total water from all drinks and food moisture under moderate temperature and activity. Wicked Recipe records beverages, not water in food, so logged drinks are not the same as EFSA total water."))
                    Text(AppLocalization.key("Activity level does not add a fixed amount. Exercise and heat losses vary with duration, intensity, temperature, humidity and the individual. The session calculator uses measured session data; it does not change the everyday estimate."))
                    Text(AppLocalization.key("The app does not collect pregnancy, breastfeeding, medical fluid restrictions or environmental measurements. These educational estimates may not apply to those situations; follow advice from your healthcare professional and do not force fluid intake."))
                    Link(AppLocalization.key("EFSA total-water reference"), destination: URL(string: "https://efsa.onlinelibrary.wiley.com/doi/10.2903/j.efsa.2010.1459")!)
                    Link(AppLocalization.key("NCEŻ fluid estimate (30 ml/kg)"), destination: URL(string: "https://ncez.pzh.gov.pl/abc-zywienia/plynne-kalorie-czy-moga-zaburzac-bilans-energetyczny-organizmu/")!)
                    Link(AppLocalization.key("IOC exercise and heat hydration consensus"), destination: URL(string: "https://bjsm.bmj.com/content/57/1/8")!)
                    Link(AppLocalization.key("National Academies water reference"), destination: URL(string: "https://www.nationalacademies.org/read/10925/chapter/6")!)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .padding(.top, 8)
            }
        }
        .headerProminence(.increased)
        .listRowBackground(Color.black.opacity(0.2))
        .listRowSeparatorTint(Color.white.opacity(0.3))
        .foregroundStyle(.white)
    }
}
