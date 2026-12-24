//
// AppTabView.swift
// RecipePlannerIOS
//
// Created by Dominika Sieńko on 16/11/2025.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Enum Zakładek
enum TabItem: String, CaseIterable {
    case home = "Home"
    case favorites = "Favorites"
    case calendar = "Calendar"
    case seasonal = "Seasonal"
    case water = "Water tracker"
    case profile = "Profile"
    case settings = "Settings"
    
    var iconName: String {
        switch self {
        case .home: return "house.fill"
        case .favorites: return "heart.fill"
        case .calendar: return "calendar"
        case .seasonal: return "leaf.fill"
        case .water: return "drop.fill"
        case .profile: return "person.crop.circle.fill"
        case .settings: return "gear"
        }
    }

    var localizedTitle: LocalizedStringKey {
        switch self {
        case .home: return "Home"
        case .favorites: return "Favorites"
        case .calendar: return "Calendar"
        case .seasonal: return "Seasonal"
        case .water: return "Water tracker"
        case .profile: return "Profile"
        case .settings: return "Settings"
        }
    }

    var tabBarTitle: LocalizedStringKey {
        switch self {
        case .home: return "Home tab label"
        case .favorites: return "Favorites"
        case .calendar: return "Calendar"
        case .seasonal: return "Seasonal tab label"
        case .water: return "Water"
        case .profile: return "Profile"
        case .settings: return "Settings tab label"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .home: return "tab.home"
        case .favorites: return "tab.favorites"
        case .calendar: return "tab.calendar"
        case .seasonal: return "tab.seasonal"
        case .water: return "tab.waterTracker"
        case .profile: return "tab.profile"
        case .settings: return "tab.settings"
        }
    }

    var screenAccessibilityIdentifier: String {
        switch self {
        case .home: return "screen.home"
        case .favorites: return "screen.favorites"
        case .calendar: return "screen.calendar"
        case .seasonal: return "screen.seasonal"
        case .water: return "screen.waterTracker"
        case .profile: return "screen.profile"
        case .settings: return "screen.settings"
        }
    }
}

struct AppTabView: View {
    @Environment(WaterManager.self) private var waterManager
    @Environment(ProfileManager.self) private var profileManager
    @Environment(\.scenePhase) private var scenePhase
    
    @State private var selectedTab: TabItem = .home
    @State private var keyboardIsVisible = false
    
// MARK: - Main
    var body: some View {
        VStack(spacing: 0) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !keyboardIsVisible {
                customTabBar()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardIsVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardIsVisible = false
        }
        .onAppear {
            waterManager.refreshCurrentDate()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                waterManager.refreshCurrentDate()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            waterManager.refreshCurrentDate()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            waterManager.refreshCurrentDate()
        }
    }
    
// MARK: - Widoki Pomocnicze
    
    private var tabContent: some View {
        ZStack {
            switch selectedTab {
            case .home:
                NavigationStack { HomeView() }
            case .favorites:
                FavoritesView()
            case .calendar:
                MealPlannerView()
            case .seasonal:
                NavigationStack { SeasonalCalendarView() }
            case .water:
                if profileManager.userProfile?.hasCurrentHealthConsent == true {
                    WaterTrackerView()
                } else {
                    ContentUnavailableView {
                        Label(AppLocalization.key("Health consent required"), systemImage: "drop")
                    } description: {
                        Text(AppLocalization.key("You can enable health data processing in Settings. Your account remains active."))
                    }
                }
            case .profile:
                ProfileView()
            case .settings:
                SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier(selectedTab.screenAccessibilityIdentifier)
    }
    
    private func customTabBar() -> some View {
        AppBottomNavigationBar(selectedTab: $selectedTab)
    }
}

/// The parent reserves this bar's measured height. Only its background extends
/// into the container safe area, leaving the controls above the home indicator.
private struct AppBottomNavigationBar: View {
    @Environment(\.displayScale) private var displayScale
    @Binding var selectedTab: TabItem

    private let backgroundColor = Color(red: 0.16, green: 0.16, blue: 0.16)

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 1 / displayScale)
                .accessibilityHidden(true)

            HStack(spacing: 0) {
                ForEach(TabItem.allCases, id: \.self) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, 4)
            .accessibilityIdentifier("navigation.bar")
        }
        .background {
            backgroundColor
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    private func tabButton(_ tab: TabItem) -> some View {
        let isSelected = selectedTab == tab

        return Button {
            selectedTab = tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 34, height: 25)
                    .background {
                        if isSelected {
                            Capsule().fill(Color.glindaPink.opacity(0.15))
                        }
                    }
                    .accessibilityHidden(true)

                Text(tab.tabBarTitle)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .allowsTightening(true)
            }
            .foregroundStyle(isSelected ? Color.glindaPink : Color.white.opacity(0.72))
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tab.localizedTitle))
        .accessibilityIdentifier(tab.accessibilityIdentifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
