//
//  RecipePlannerIOSUITests.swift
//  RecipePlannerIOSUITests
//
//  Created by Dominika Sieńko on 26/12/2025.
//

import XCTest

final class RecipePlannerIOSUITests: XCTestCase {

    let app = XCUIApplication()

    override func setUpWithError() throws {
        // Zatrzymuje testy w momencie wystąpienia pierwszego błędu
        continueAfterFailure = false
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-appLanguagePreference", "system"]
        // Uruchamia aplikację przed każdym testem
        app.launch()
    }

    @MainActor
    func testDailyMealAssignmentUsesSavedRecipeAndSurvivesCalendarNavigationAndRelaunch() throws {
        openMealPlanner()
        selectCalendarMode("day")
        app.buttons["mealPlanner.nextPeriod"].tap()
        tapWhenHittable(app.buttons["mealPlanner.add.lunch"])
        let selectedDateIdentifier = selectedDailyDateIdentifier()

        let recipeName = try assignFirstSavedRecipe(mealType: "lunch")
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "lunch", recipeName: recipeName)

        selectCalendarMode("week")
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "lunch", recipeName: recipeName)
        selectCalendarMode("month")
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "lunch", recipeName: recipeName)

        app.terminate()
        app.launch()
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.calendarTab, name: "Calendar")
        selectCalendarMode("day")
        app.buttons["mealPlanner.nextPeriod"].tap()
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "lunch", recipeName: recipeName, timeout: 20)
    }

    @MainActor
    func testWeeklyMealAssignmentUsesTheChosenNonFirstDay() throws {
        openMealPlanner()
        selectCalendarMode("week")
        app.buttons["mealPlanner.nextPeriod"].tap()

        let weeklySlotPredicate = NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
            "mealPlanner.day.",
            ".add"
        )
        let weeklySlots = app.buttons.matching(weeklySlotPredicate)
        for _ in 0..<5 where weeklySlots.count < 2 {
            app.swipeUp()
        }
        XCTAssertGreaterThanOrEqual(weeklySlots.count, 2, "At least two dates in the displayed week should be available to select.")
        let selectedSlot = weeklySlots.element(boundBy: 1)
        let selectedDateIdentifier = String(selectedSlot.identifier.dropLast(".add".count))
        tapWhenHittable(selectedSlot)

        let recipeName = try assignFirstSavedRecipe(mealType: "dinner")
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "dinner", recipeName: recipeName)
        XCTAssertTrue(app.buttons["\(selectedDateIdentifier).add"].exists, "The selected date should remain in the displayed week after saving.")
    }

    @MainActor
    func testMonthlyMealAssignmentUsesTheSelectedDate() throws {
        openMealPlanner()
        selectCalendarMode("month")
        app.buttons["mealPlanner.nextPeriod"].tap()

        let dayButtons = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "mealPlanner.day.")
        )
        XCTAssertGreaterThan(dayButtons.count, 6, "The monthly calendar should expose its selectable dates.")
        let selectedDateCell = dayButtons.element(boundBy: 12)
        let selectedDateIdentifier = selectedDateCell.identifier
        tapWhenHittable(selectedDateCell)

        let addDinner = app.buttons["mealPlanner.add.dinner"]
        for _ in 0..<5 where !addDinner.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(addDinner.isHittable, "The selected date's meal category should be reachable in monthly details.")
        addDinner.tap()

        let recipeName = try assignFirstSavedRecipe(mealType: "dinner")
        assertPlannedEntryAppears(on: selectedDateIdentifier, mealType: "dinner", recipeName: recipeName)
        XCTAssertTrue(app.buttons[selectedDateIdentifier].exists, "The monthly calendar should retain the date used for the assignment.")
    }

    @MainActor
    private func openMealPlanner() {
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.calendarTab, name: "Calendar")
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "mealPlanner.viewMode")
                .firstMatch.waitForExistence(timeout: 10),
            "The meal planner should be ready before selecting a calendar date."
        )
    }

    @MainActor
    private func selectCalendarMode(_ mode: String) {
        let modeControl = app.descendants(matching: .any)
            .matching(identifier: "mealPlanner.mode.\(mode)")
            .firstMatch
        XCTAssertTrue(modeControl.waitForExistence(timeout: 10), "The \(mode) calendar view should be selectable.")
        modeControl.tap()
    }

    @MainActor
    private func assignFirstSavedRecipe(mealType: String) throws -> String {
        let mealTypeControl = app.descendants(matching: .any)
            .matching(identifier: "mealPlanner.mealType.\(mealType)")
            .firstMatch
        XCTAssertTrue(mealTypeControl.waitForExistence(timeout: 10), "A meal category should be available in the assignment sheet.")
        mealTypeControl.tap()

        let recipeRows = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "mealPlanner.recipe.")
        )
        let retryButton = app.buttons["mealPlanner.retryRecipes"]
        if retryButton.waitForExistence(timeout: 8) {
            retryButton.tap()
        }
        XCTAssertTrue(
            recipeRows.firstMatch.waitForExistence(timeout: 25),
            "The recipe picker must load at least one real recipe saved by the authenticated test account."
        )
        let recipeRow = recipeRows.firstMatch
        let recipeID = String(recipeRow.identifier.dropFirst("mealPlanner.recipe.".count))
        let recipeNameElement = app.descendants(matching: .any)
            .matching(identifier: "mealPlanner.recipeName.\(recipeID)")
            .firstMatch
        XCTAssertTrue(recipeNameElement.waitForExistence(timeout: 5), "The saved recipe's actual name should be exposed in the picker.")
        let recipeName = recipeNameElement.label
        XCTAssertFalse(recipeName.isEmpty, "The saved recipe row should expose its actual name.")
        recipeRow.tap()

        let servingsStepper = app.descendants(matching: .any)
            .matching(identifier: "mealPlanner.servings")
            .firstMatch
        XCTAssertTrue(servingsStepper.waitForExistence(timeout: 5), "Planned servings should be editable independently of the saved recipe.")

        let saveButton = app.buttons["mealPlanner.save"]
        XCTAssertTrue(saveButton.isEnabled, "A selected saved recipe should enable the save action.")
        saveButton.tap()

        let duplicatePrompt = app.alerts.firstMatch
        if duplicatePrompt.waitForExistence(timeout: 2), duplicatePrompt.buttons["Add another planned meal"].exists {
            duplicatePrompt.buttons["Add another planned meal"].tap()
        }
        let savedAlert = app.alerts["Meal plan saved"]
        XCTAssertTrue(savedAlert.waitForExistence(timeout: 25), "The app should confirm only after the planned meal is persisted.")
        savedAlert.buttons["OK"].tap()
        return recipeName
    }

    @MainActor
    private func selectedDailyDateIdentifier() -> String {
        let heading = app.staticTexts.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "mealPlanner.selectedDate.")
        ).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "The selected day should be identifiable before opening the recipe picker.")
        return "mealPlanner.day." + heading.identifier.replacingOccurrences(of: "mealPlanner.selectedDate.", with: "")
    }

    @MainActor
    private func assertPlannedEntryAppears(
        on dateIdentifier: String,
        mealType: String,
        recipeName: String,
        timeout: TimeInterval = 15
    ) {
        let dateToken = dateIdentifier.replacingOccurrences(of: "mealPlanner.day.", with: "")
        let entryPrefix = "mealPlanner.entry.\(dateToken).\(mealType)."
        let entry = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", entryPrefix)
        ).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: timeout), "The planned meal must be stored under the exact selected date and category.")
        XCTAssertTrue(entry.label.contains(recipeName), "The planned row should display the name of the selected saved recipe.")
    }

    @MainActor
    private func tapWhenHittable(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "The calendar control should exist before it is activated.")
        for _ in 0..<6 where !element.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable, "The calendar control should be reachable by scrolling.")
        element.tap()
    }

    /// Tests that the main custom navigation controls are visible and available.
    @MainActor
    func testNavigationTabBarItemsExist() throws {
        // AppTabView uses a custom horizontal navigation bar, not a native TabView.
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.homeTab, name: "Home").exists,
            "The Home tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.calendarTab, name: "Calendar").exists,
            "The Calendar tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.waterTrackerTab, name: "Water tracker").exists,
            "The Water tracker tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.profileTab, name: "Profile").exists,
            "The Profile tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.favoritesTab, name: "Favorites").exists,
            "The Favorites tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.seasonalTab, name: "Seasonal").exists,
            "The Seasonal tab should be visible."
        )
        XCTAssertTrue(
            waitForCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.settingsTab, name: "Settings").exists,
            "The Settings tab should be visible."
        )
    }

    /// Verifies tab labels resolve through the app locale for explicit and system language preferences.
    @MainActor
    func testTabBarLabelsFollowAppLanguagePreference() throws {
        let tabIdentifiers = [
            RecipePlannerUITestIdentifiers.homeTab,
            RecipePlannerUITestIdentifiers.favoritesTab,
            RecipePlannerUITestIdentifiers.calendarTab,
            RecipePlannerUITestIdentifiers.seasonalTab,
            RecipePlannerUITestIdentifiers.waterTrackerTab,
            RecipePlannerUITestIdentifiers.profileTab,
            RecipePlannerUITestIdentifiers.settingsTab
        ]
        let localizedLabels: [String: [String]] = [
            "en": ["Home", "Favorites", "Calendar", "Seasonal", "Water tracker", "Profile", "Settings"],
            "pl": ["Strona główna", "Ulubione", "Kalendarz", "Sezonowe", "Monitor wody", "Profil", "Ustawienia"],
            "de": ["Startseite", "Favoriten", "Kalender", "Saisonal", "Wassertracker", "Profil", "Einstellungen"],
            "fr": ["Accueil", "Favoris", "Calendrier", "De saison", "Suivi d’eau", "Profil", "Paramètres"],
            "es": ["Inicio", "Favoritos", "Calendario", "De temporada", "Registro de agua", "Perfil", "Ajustes"],
            "it": ["Pagina iniziale", "Preferiti", "Calendario", "Di stagione", "Monitor idratazione", "Profilo", "Impostazioni"]
        ]
        let locales = ["en", "pl", "de", "fr", "es", "it"]

        for language in locales {
            app.terminate()
            app.launchArguments = [
                "-AppleLanguages", "(en)",
                "-AppleLocale", "en_US",
                "-appLanguagePreference", language
            ]
            app.launch()

            let expectedLabels = try XCTUnwrap(localizedLabels[language])
            var previousTabMaxX: CGFloat?
            for (index, identifier) in tabIdentifiers.enumerated() {
                let tab = waitForCustomTab(in: app, identifier: identifier, name: expectedLabels[index])
                XCTAssertEqual(tab.label, expectedLabels[index], "Incorrect tab label for app language \(language).")
                XCTAssertGreaterThanOrEqual(tab.frame.width, 44, "Tab touch targets should remain usable in \(language).")
                if let previousTabMaxX {
                    XCTAssertLessThanOrEqual(previousTabMaxX, tab.frame.minX + 1, "Tab controls must not overlap in \(language).")
                }
                previousTabMaxX = tab.frame.maxX
            }
        }

        // The app uses Locale.autoupdatingCurrent when the preference is "system".
        app.terminate()
        app.launchArguments = [
            "-AppleLanguages", "(de)",
            "-AppleLocale", "de_DE",
            "-appLanguagePreference", "system"
        ]
        app.launch()
        for (index, identifier) in tabIdentifiers.enumerated() {
            let tab = waitForCustomTab(in: app, identifier: identifier, name: localizedLabels["de"]![index])
            XCTAssertEqual(tab.label, localizedLabels["de"]![index], "System language should supply the German tab label.")
        }
    }

    /// Verifies the root content area stays above the shared bar on every tab.
    @MainActor
    func testEveryTabContentAreaEndsAboveCustomTabBar() throws {
        let tabs: [(identifier: String, name: String, screenIdentifier: String)] = [
            (RecipePlannerUITestIdentifiers.homeTab, "Home", "screen.home"),
            (RecipePlannerUITestIdentifiers.favoritesTab, "Favorites", "screen.favorites"),
            (RecipePlannerUITestIdentifiers.calendarTab, "Calendar", "screen.calendar"),
            (RecipePlannerUITestIdentifiers.seasonalTab, "Seasonal", "screen.seasonal"),
            (RecipePlannerUITestIdentifiers.waterTrackerTab, "Water tracker", "screen.waterTracker"),
            (RecipePlannerUITestIdentifiers.profileTab, "Profile", "screen.profile"),
            (RecipePlannerUITestIdentifiers.settingsTab, "Settings", "screen.settings")
        ]

        // Measure against real tab controls instead of relying on wrapper geometry.
        _ = waitForCustomTab(
            in: app,
            identifier: RecipePlannerUITestIdentifiers.homeTab,
            name: "Home"
        )

        for tab in tabs {
            let tabButton = tapCustomTab(in: app, identifier: tab.identifier, name: tab.name)
            XCTAssertGreaterThanOrEqual(
                tabButton.frame.height,
                44,
                "The \(tab.name) tab must keep an accessible minimum touch height."
            )

            let screen = app.descendants(matching: .any)
                .matching(identifier: tab.screenIdentifier)
                .firstMatch
            XCTAssertTrue(screen.waitForExistence(timeout: 10), "The \(tab.name) screen should be available.")
            XCTAssertLessThanOrEqual(
                screen.frame.maxY,
                tabButton.frame.minY + 1,
                "The \(tab.name) content container must end above the custom tab bar."
            )
        }
    }

    /// The shopping-list action is pinned outside the scroll content so the last note stays reachable.
    @MainActor
    func testShoppingListBottomActionDoesNotCoverScrollableContent() throws {
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.calendarTab, name: "Calendar")

        let shoppingListButton = app.buttons["mealPlanner.shoppingList"]
        XCTAssertTrue(shoppingListButton.waitForExistence(timeout: 10), "The shopping-list action should be available from Meal Plan.")
        shoppingListButton.tap()

        let addButton = app.buttons["shoppingList.addItem"]
        let finalNote = app.staticTexts["shoppingList.footerNote"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10), "The pinned add action should be visible in Shopping List.")
        XCTAssertTrue(finalNote.waitForExistence(timeout: 10), "The end of the shopping-list content should be present.")

        for _ in 0..<12 where !finalNote.isHittable {
            app.swipeUp()
        }

        XCTAssertTrue(finalNote.isHittable, "The final scroll content should remain reachable above the pinned action.")
        XCTAssertTrue(addButton.isHittable, "The pinned add action should remain tappable.")
        XCTAssertLessThanOrEqual(finalNote.frame.maxY, addButton.frame.minY, "The action must not cover the final content.")
    }

    /// Verifies the bottom action in a real recipe detail remains visible above the tab bar.
    @MainActor
    func testRecipeDetailBottomActionRemainsAccessibleAboveTabBar() throws {
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.homeTab, name: "Home")

        let recipeCards = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", RecipePlannerUITestIdentifiers.homeRecipeCardPrefix)
        )
        let recipeCard = recipeCards.firstMatch
        XCTAssertTrue(recipeCard.waitForExistence(timeout: 15), "The authenticated test account must have a saved recipe.")
        for _ in 0..<8 where !recipeCard.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(recipeCard.isHittable, "A saved recipe card should be reachable from Home.")
        recipeCard.tap()

        let backButton = app.buttons[RecipePlannerUITestIdentifiers.recipeDetailBack]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10), "The recipe detail screen should open with its navigation controls.")
        let calculateButton = app.buttons[RecipePlannerUITestIdentifiers.recipeCalculateNutrition]
        XCTAssertTrue(
            calculateButton.waitForExistence(timeout: 10),
            "The test recipe must have no stored nutrition so the screenshot's green action is present."
        )

        for _ in 0..<12 where !calculateButton.isHittable {
            app.swipeUp()
        }

        XCTAssertTrue(calculateButton.isHittable, "The full green nutrition action should be tappable at the end of the detail page.")
        XCTAssertFalse(backButton.isHittable, "The fixed top controls should leave the content area as it scrolls beneath them.")

        let homeTabButton = app.buttons[RecipePlannerUITestIdentifiers.homeTab]
        XCTAssertLessThanOrEqual(
            calculateButton.frame.maxY,
            homeTabButton.frame.minY,
            "The green action must be completely above the bottom tab bar."
        )
        attachScreenshot(named: "Recipe detail action above custom tab bar")
    }

    @MainActor
    private func openSavedRecipeForLayoutCheck() {
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.homeTab, name: "Home")
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", RecipePlannerUITestIdentifiers.homeRecipeCardPrefix)
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "The test account needs a saved recipe.")
        for _ in 0..<12 where !card.isHittable { app.swipeUp() }
        XCTAssertTrue(card.isHittable)
        card.tap()
        XCTAssertTrue(app.buttons[RecipePlannerUITestIdentifiers.recipeDetailBack].waitForExistence(timeout: 10))
    }

    @MainActor
    func testEditRecipeDeleteActionClearsTabBar() throws {
        openSavedRecipeForLayoutCheck()
        let edit = app.buttons["recipe.detail.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let delete = app.buttons["recipe.edit.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        for _ in 0..<25 where !delete.isHittable { app.swipeUp() }
        let tab = app.buttons[RecipePlannerUITestIdentifiers.homeTab]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(delete.isHittable)
        XCTAssertLessThanOrEqual(delete.frame.maxY, tab.frame.minY)
        attachScreenshot(named: "Edit recipe delete action above tab bar")
    }

    @MainActor
    func testRecipeNutritionSourceClearsTabBar() throws {
        openSavedRecipeForLayoutCheck()
        let source = app.links["recipe.nutrition.usda"]
        XCTAssertTrue(source.waitForExistence(timeout: 10), "The first saved recipe must have stored nutrition data.")
        for _ in 0..<25 where !source.isHittable { app.swipeUp() }
        let tab = app.buttons[RecipePlannerUITestIdentifiers.homeTab]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(source.isHittable)
        XCTAssertLessThanOrEqual(source.frame.maxY, tab.frame.minY)
        attachScreenshot(named: "Recipe nutrition source above tab bar")
    }

    /// Checks that navigation returns after editing and leaves room for the keyboard.
    @MainActor
    func testTabBarReturnsAfterSearchAndRecipeEntry() throws {
        tapCustomTab(
            in: app,
            identifier: RecipePlannerUITestIdentifiers.homeTab,
            name: "Home"
        )

        let homeTabButton = app.buttons[RecipePlannerUITestIdentifiers.homeTab]
        XCTAssertTrue(homeTabButton.waitForExistence(timeout: 10), "The Home tab should be visible.")
        XCTAssertGreaterThan(homeTabButton.frame.height, 0, "The tab control should have a measurable frame.")

        let searchField = app.textFields[RecipePlannerUITestIdentifiers.homeSearch]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "The Home recipe search field should be available.")
        searchField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Focusing search should present the keyboard.")
        searchField.typeText("pasta")
        XCTAssertEqual(searchField.value as? String, "pasta", "Search should continue accepting text while the keyboard is visible.")
        XCTAssertTrue(homeTabButton.waitForNonExistence(timeout: 5), "Navigation should leave room for the search keyboard.")
        attachScreenshot(named: "Home search with keyboard")

        let returnKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "return")
        ).firstMatch
        if returnKey.waitForExistence(timeout: 2) {
            returnKey.tap()
        } else {
            searchField.typeText("\n")
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Submitting the search should dismiss the keyboard.")
        XCTAssertTrue(homeTabButton.waitForExistence(timeout: 5), "Navigation should return after search.")

        let addRecipeLink = app.descendants(matching: .any)
            .matching(identifier: RecipePlannerUITestIdentifiers.addRecipeLink)
            .firstMatch
        XCTAssertTrue(addRecipeLink.waitForExistence(timeout: 5), "The Add recipe navigation control should be available.")
        addRecipeLink.tap()
        XCTAssertTrue(app.navigationBars["Add Recipe"].waitForExistence(timeout: 10), "The recipe form should open.")

        let recipeNameField = app.textFields[RecipePlannerUITestIdentifiers.addRecipeName]
        XCTAssertTrue(recipeNameField.waitForExistence(timeout: 5), "The recipe name field should be available.")
        recipeNameField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Focusing the recipe name should present the keyboard.")
        recipeNameField.typeText("Keyboard layout check")
        XCTAssertEqual(recipeNameField.value as? String, "Keyboard layout check")
        XCTAssertTrue(homeTabButton.waitForNonExistence(timeout: 5), "Navigation should leave room for recipe entry.")
        attachScreenshot(named: "Recipe entry with keyboard")
    }

    /// Symuluje przejście do ekranu dodawania wody i sprawdza interakcję.
    @MainActor
    func testWaterTrackerNavigation() throws {
        tapCustomTab(
            in: app,
            identifier: RecipePlannerUITestIdentifiers.waterTrackerTab,
            name: "Water tracker"
        )

        XCTAssertTrue(
            app.navigationBars["Hydration Tracker"].waitForExistence(timeout: 10),
            "The Hydration Tracker screen should load after selecting Water tracker."
        )
    }

    /// Testuje proces nawigacji do ustawień profilu.
    @MainActor
    func testProfileSettingsNavigation() throws {
        // Profile and Settings are separate destinations in the current custom bar.
        tapCustomTab(
            in: app,
            identifier: RecipePlannerUITestIdentifiers.profileTab,
            name: "Profile"
        )
        XCTAssertTrue(
            app.navigationBars["My Profile"].waitForExistence(timeout: 10),
            "The profile screen should appear after selecting Profile."
        )

        tapCustomTab(
            in: app,
            identifier: RecipePlannerUITestIdentifiers.settingsTab,
            name: "Settings"
        )
        XCTAssertTrue(
            app.navigationBars["Settings"].waitForExistence(timeout: 10),
            "The settings screen should appear after selecting Settings."
        )
    }

    /// Checks the editor's dismissal control and navigation while editing instructions.
    @MainActor
    func testRecipeInstructionEditingKeepsControlsVisible() throws {
        tapCustomTab(in: app, identifier: RecipePlannerUITestIdentifiers.homeTab, name: "Home")
        let addRecipeLink = app.descendants(matching: .any)
            .matching(identifier: RecipePlannerUITestIdentifiers.addRecipeLink).firstMatch
        XCTAssertTrue(addRecipeLink.waitForExistence(timeout: 10))
        addRecipeLink.tap()
        XCTAssertTrue(app.navigationBars["Add Recipe"].waitForExistence(timeout: 10))

        let instruction = app.textViews.firstMatch
        for _ in 0..<8 where !instruction.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(instruction.isHittable, "The instruction editor should be reachable.")
        instruction.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        instruction.typeText("Preheat the oven.\nPrepare the tray.")
        XCTAssertEqual(instruction.value as? String, "Preheat the oven.\nPrepare the tray.")

        let done = app.buttons["keyboard.dismiss"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Done should be available while editing.")
        XCTAssertLessThanOrEqual(done.frame.maxY, keyboard.frame.minY + 2, "Done should sit above the keyboard.")
        attachScreenshot(named: "Recipe instructions with keyboard")
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertEqual(instruction.value as? String, "Preheat the oven.\nPrepare the tray.")
        let homeTab = app.buttons[RecipePlannerUITestIdentifiers.homeTab]
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(instruction.frame.maxY, homeTab.frame.minY + 2)
    }

    @MainActor
    func testLoginKeyboardDismissalPreservesInput() throws {
        let emailField = app.textFields[RecipePlannerUITestIdentifiers.emailField]
        let passwordField = app.secureTextFields[RecipePlannerUITestIdentifiers.passwordField]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10), "The login form should load.")
        emailField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        emailField.typeText("keyboard@example.invalid")
        passwordField.tap()
        XCTAssertEqual(emailField.value as? String, "keyboard@example.invalid")
        let done = app.buttons["keyboard.dismiss"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "The keyboard dismissal control should be available.")
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Done should dismiss the keyboard.")
        XCTAssertEqual(emailField.value as? String, "keyboard@example.invalid", "Dismissal should preserve entered text.")
    }

    /// Verifies the unauthenticated form remains available in portrait and a short landscape viewport.
    @MainActor
    func testLoginLayoutAdaptsToCompactAndWideLayouts() throws {
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }

        let emailField = app.textFields[RecipePlannerUITestIdentifiers.emailField]
        let passwordField = app.secureTextFields[RecipePlannerUITestIdentifiers.passwordField]
        let loginButton = app.buttons[RecipePlannerUITestIdentifiers.loginButton]

        XCTAssertTrue(emailField.waitForExistence(timeout: 10), "The login form should load.")
        XCTAssertTrue(passwordField.exists, "The password field should remain in the login form.")
        XCTAssertTrue(loginButton.exists, "The login action should remain available.")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard should open only after the user focuses a field.")
        assertLoginControlsFitHorizontally([emailField, passwordField, loginButton], in: app)
        attachScreenshot(named: "Login portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(emailField.waitForExistence(timeout: 10), "The email field should survive rotation.")
        XCTAssertTrue(passwordField.exists, "The password field should survive rotation.")
        XCTAssertTrue(loginButton.exists, "The login action should survive rotation.")
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
        assertLoginControlsFitHorizontally([emailField, passwordField, loginButton], in: app)

        let loginScrollView = app.scrollViews.firstMatch
        XCTAssertTrue(loginScrollView.exists, "The login content should remain scrollable in the shorter viewport.")
        for _ in 0..<4 where !loginButton.isHittable {
            loginScrollView.swipeUp()
        }
        XCTAssertTrue(loginButton.isHittable, "The login action should be reachable by scrolling in landscape.")
        attachScreenshot(named: "Login landscape")

        for _ in 0..<4 where !emailField.isHittable {
            loginScrollView.swipeDown()
        }
        XCTAssertTrue(emailField.isHittable, "The email field should remain reachable after scrolling.")
        emailField.tap()

        let keyboardTipContinue = app.buttons["Continue"]
        if keyboardTipContinue.exists {
            keyboardTipContinue.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Focusing Email should show the keyboard.")
        attachScreenshot(named: "Login landscape with keyboard")

        for _ in 0..<4 where !loginButton.isHittable {
            loginScrollView.swipeUp()
        }
        XCTAssertTrue(loginButton.isHittable, "Scrolling with the keyboard open should make the login action reachable.")
    }

    /// Testuje wydajność uruchamiania aplikacji.
    @MainActor
    func testLaunchPerformance() throws {
        if #available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 7.0, *) {
            measure(metrics: [XCTApplicationLaunchMetric()]) {
                XCUIApplication().launch()
            }
        }
    }

    @MainActor
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func assertLoginControlsFitHorizontally(_ controls: [XCUIElement], in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, 0, "The application window should have a measurable width.")
        for control in controls {
            XCTAssertGreaterThanOrEqual(
                control.frame.minX,
                window.minX,
                "\(control.identifier) should not extend past the leading edge of the screen."
            )
            XCTAssertLessThanOrEqual(
                control.frame.maxX,
                window.maxX,
                "\(control.identifier) should not extend past the trailing edge of the screen."
            )
        }
    }
}
