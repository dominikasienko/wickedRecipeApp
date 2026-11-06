import Foundation
import Observation
import FirebaseAuth
import FirebaseFirestore

@Observable
class ShoppingListManager {
    private static let legacyStorageKey = "ShoppingListItems"
    private static let legacyDateKey = "ShoppingListDates"
    private static let migrationKey = "ShoppingListItemsUserScopeMigrationComplete"

    struct PlanningPeriod: Codable, Equatable {
        let startDate: Date?
        let endDate: Date?
    }

    private struct CloudShoppingList: Codable {
        let userId: String
        var items: [ShoppingListItem]
        var startDate: Date?
        var endDate: Date?
        var updatedAt: Date
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let db = Firestore.firestore()
    @ObservationIgnored private var cloudListener: ListenerRegistration?
    @ObservationIgnored private var cloudSaveTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCloudSnapshot: CloudShoppingList?
    @ObservationIgnored private var activeUserID: String?
    @ObservationIgnored private var storageKey: String
    @ObservationIgnored private var dateKey: String

    var shoppingList: [ShoppingListItem] = []
    var currentStartDate: Date?
    var currentEndDate: Date?
    private(set) var hasSyncError = false

    init(defaults: UserDefaults = .standard, userID: String? = nil) {
        self.defaults = defaults
        self.activeUserID = nil
        self.storageKey = Self.legacyStorageKey
        self.dateKey = Self.legacyDateKey

        if let userID {
            load(forUserID: userID)
        } else {
            loadStoredList()
        }
    }

    /// Loads a separate local list for the signed-in account. Legacy unscoped data is
    /// moved to the first account that opens the upgraded app, then removed from its
    /// old keys so another account cannot inherit it.
    func load(forUserID userID: String) {
        guard !userID.isEmpty, activeUserID != userID else { return }

        shoppingList = []
        currentStartDate = nil
        currentEndDate = nil
        activeUserID = userID
        storageKey = Self.itemsKey(for: userID)
        dateKey = Self.datesKey(for: userID)

        if defaults.data(forKey: storageKey) != nil || defaults.data(forKey: dateKey) != nil {
            loadStoredList()
            startCloudSyncIfAuthenticated(for: userID)
            return
        }

        if !defaults.bool(forKey: Self.migrationKey) {
            if let legacyItems = defaults.data(forKey: Self.legacyStorageKey) {
                defaults.set(legacyItems, forKey: storageKey)
            }
            if let legacyDates = defaults.data(forKey: Self.legacyDateKey) {
                defaults.set(legacyDates, forKey: dateKey)
            }
            defaults.removeObject(forKey: Self.legacyStorageKey)
            defaults.removeObject(forKey: Self.legacyDateKey)
            defaults.set(true, forKey: Self.migrationKey)
            loadStoredList()
        }
        startCloudSyncIfAuthenticated(for: userID)
    }

    private func loadStoredList() {
        if let savedData = defaults.data(forKey: storageKey) {
            do {
                shoppingList = try JSONDecoder().decode([ShoppingListItem].self, from: savedData)
            } catch {
                print("Failed to decode shopping list: \(error.localizedDescription)")
            }
        }

        if let savedDates = defaults.data(forKey: dateKey) {
            do {
                let period = try JSONDecoder().decode(PlanningPeriod.self, from: savedDates)
                currentStartDate = period.startDate
                currentEndDate = period.endDate
            } catch {
                print("Failed to decode shopping-list period: \(error.localizedDescription)")
            }
        }
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(shoppingList), forKey: storageKey)
            let period = PlanningPeriod(startDate: currentStartDate, endDate: currentEndDate)
            defaults.set(try JSONEncoder().encode(period), forKey: dateKey)
            scheduleCloudSave()
        } catch {
            print("Failed to save shopping list: \(error.localizedDescription)")
        }
    }

    private func startCloudSyncIfAuthenticated(for userID: String) {
        guard Auth.auth().currentUser?.uid == userID else { return }
        cloudListener?.remove()
        let document = db.collection("users").document(userID)
            .collection("shoppingLists").document("current")
        cloudListener = document.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            guard let self else { return }
            Task { @MainActor in
                guard self.activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                if error != nil {
                    self.hasSyncError = true
                    return
                }
                guard let snapshot,
                      !snapshot.metadata.isFromCache,
                      !snapshot.metadata.hasPendingWrites,
                      self.pendingCloudSnapshot == nil else { return }
                if snapshot.exists {
                    do {
                        let cloudList = try snapshot.data(as: CloudShoppingList.self)
                        guard cloudList.userId == userID else {
                            self.hasSyncError = true
                            return
                        }
                        self.shoppingList = cloudList.items
                        self.currentStartDate = cloudList.startDate
                        self.currentEndDate = cloudList.endDate
                        try self.persistLocalSnapshot()
                        self.hasSyncError = false
                    } catch {
                        self.hasSyncError = true
                    }
                } else {
                    self.scheduleCloudSave()
                }
            }
        }
    }

    private func persistLocalSnapshot() throws {
        defaults.set(try JSONEncoder().encode(shoppingList), forKey: storageKey)
        let period = PlanningPeriod(startDate: currentStartDate, endDate: currentEndDate)
        defaults.set(try JSONEncoder().encode(period), forKey: dateKey)
    }

    private func scheduleCloudSave() {
        guard let userID = activeUserID,
              Auth.auth().currentUser?.uid == userID else { return }
        cloudSaveTask?.cancel()
        let snapshot = CloudShoppingList(
            userId: userID,
            items: shoppingList,
            startDate: currentStartDate,
            endDate: currentEndDate,
            updatedAt: Date()
        )
        pendingCloudSnapshot = snapshot
        cloudSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(350))
                guard self.activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                var data = try Firestore.Encoder().encode(snapshot)
                data["updatedAt"] = FieldValue.serverTimestamp()
                try await self.db.collection("users").document(userID)
                    .collection("shoppingLists").document("current")
                    .setData(data)
                guard !Task.isCancelled,
                      self.activeUserID == userID,
                      Auth.auth().currentUser?.uid == userID else { return }
                self.pendingCloudSnapshot = nil
                self.hasSyncError = false
            } catch is CancellationError {
                return
            } catch {
                self.hasSyncError = true
            }
        }
    }

    func retryCloudSync() {
        guard let userID = activeUserID,
              Auth.auth().currentUser?.uid == userID else { return }
        hasSyncError = false
        if pendingCloudSnapshot != nil {
            scheduleCloudSave()
        } else {
            startCloudSyncIfAuthenticated(for: userID)
        }
    }

    func setList(_ items: [ShoppingListItem], from startDate: Date? = nil, to endDate: Date? = nil) {
        shoppingList = items
        currentStartDate = startDate
        currentEndDate = endDate
        save()
    }

    func addItem(_ item: ShoppingListItem) {
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !shoppingList.contains(where: { $0.id == item.id }) else { return }
        shoppingList.append(item)
        save()
    }

    func updateItem(_ item: ShoppingListItem) {
        guard let index = shoppingList.firstIndex(where: { $0.id == item.id }) else { return }
        var updated = item
        updated.name = ShoppingListGenerator.cleanedName(updated.name)
        updated.isManuallyEdited = !updated.isManuallyAdded || updated.isManuallyEdited
        shoppingList[index] = updated
        save()
    }

    func toggleCompletion(_ item: ShoppingListItem) {
        guard let index = shoppingList.firstIndex(where: { $0.id == item.id }),
              !shoppingList[index].isExcludedFromGeneration else { return }
        shoppingList[index].isCompleted.toggle()
        save()
    }

    /// Removing a generated row leaves a hidden tombstone so refreshing the same
    /// period does not silently put it back. Custom rows are removed outright.
    func deleteItem(_ item: ShoppingListItem) {
        guard let index = shoppingList.firstIndex(where: { $0.id == item.id }) else { return }
        if shoppingList[index].isManuallyAdded {
            shoppingList.remove(at: index)
        } else {
            shoppingList[index].isExcludedFromGeneration = true
            if shoppingList[index].ingredientIdentityKey == nil {
                shoppingList[index].ingredientIdentityKey = ShoppingListGenerator.normalizedIngredientIdentity(item.name)
            }
        }
        save()
    }

    func clearAll() {
        shoppingList = []
        currentStartDate = nil
        currentEndDate = nil
        save()
    }

    /// Clears only in-memory state when signing out; persisted account data remains
    /// available when that same account signs in again.
    func clearLocalData() {
        cloudListener?.remove()
        cloudListener = nil
        cloudSaveTask?.cancel()
        cloudSaveTask = nil
        pendingCloudSnapshot = nil
        shoppingList = []
        currentStartDate = nil
        currentEndDate = nil
        activeUserID = nil
        storageKey = Self.legacyStorageKey
        dateKey = Self.legacyDateKey
        hasSyncError = false
    }

    func regenerate(
        from entries: [MealPlanEntry],
        recipes: [Recipe],
        within range: MealPlanningDateRange,
        calendar: Calendar = .current
    ) {
        let samePeriod = Self.samePeriod(
            currentStartDate,
            currentEndDate,
            range,
            calendar: calendar
        )
        let oldItems = shoppingList
        let manualItems = oldItems.filter { $0.isManuallyAdded && !$0.isExcludedFromGeneration }
        let tombstones = samePeriod ? oldItems.filter(\.isExcludedFromGeneration) : []
        let oldGenerated = samePeriod ? oldItems.filter { !$0.isManuallyAdded && !$0.isExcludedFromGeneration } : []

        let completedByGenerationKey = Dictionary(
            oldGenerated.compactMap { item -> (String, ShoppingListItem)? in
                guard let key = item.generationKey else { return nil }
                return (key, item)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let legacyByIdentity = Dictionary(
            oldGenerated.filter { $0.generationKey == nil && $0.ingredientIdentityKey == nil }.map {
                (ShoppingListGenerator.normalizedIngredientIdentity($0.name), $0)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let excludedGenerationKeys = Set(tombstones.compactMap(\.generationKey))
        let excludedLegacyIdentities = Set(tombstones.filter { $0.generationKey == nil }.compactMap { item in
            item.ingredientIdentityKey ?? ShoppingListGenerator.normalizedIngredientIdentity(item.name)
        })

        var generated = ShoppingListGenerator.generate(
            from: entries,
            recipes: recipes,
            within: range,
            calendar: calendar
        )
        var reusedPreviousIDs = Set<UUID>()
        generated = generated.compactMap { fresh in
            let identity = fresh.ingredientIdentityKey ?? ShoppingListGenerator.normalizedIngredientIdentity(fresh.name)
            guard !excludedGenerationKeys.contains(fresh.generationKey ?? ""),
                  !excludedLegacyIdentities.contains(identity) else { return nil }

            var item = fresh
            let previous = fresh.generationKey.flatMap { completedByGenerationKey[$0] }
                ?? legacyByIdentity[identity]
            if let previous, reusedPreviousIDs.insert(previous.id).inserted {
                item.id = previous.id
                item.isCompleted = previous.isCompleted
                if previous.isManuallyEdited {
                    item.name = previous.name
                    item.quantity = previous.quantity
                    item.unit = previous.unit
                    item.isManuallyEdited = true
                }
            }
            return item
        }

        shoppingList = generated + manualItems + tombstones
        currentStartDate = range.startDate
        currentEndDate = range.lastDay(calendar: calendar)
        save()
    }

    static func samePeriod(
        _ startDate: Date?,
        _ endDate: Date?,
        _ range: MealPlanningDateRange,
        calendar: Calendar
    ) -> Bool {
        guard let startDate, let endDate else { return false }
        return calendar.isDate(startDate, inSameDayAs: range.startDate)
            && calendar.isDate(endDate, inSameDayAs: range.lastDay(calendar: calendar))
    }

    static func normalizedIngredientKey(for rawName: String) -> String {
        ShoppingListGenerator.normalizedIngredientIdentity(rawName)
    }

    static func cleanedIngredientName(_ rawName: String) -> String {
        ShoppingListGenerator.cleanedName(rawName)
    }

    static func generateList(
        from entries: [MealPlanEntry],
        allRecipes: [Recipe],
        within range: MealPlanningDateRange? = nil,
        calendar: Calendar = .current
    ) -> [ShoppingListItem] {
        ShoppingListGenerator.generate(from: entries, recipes: allRecipes, within: range, calendar: calendar)
    }

    private static func itemsKey(for userID: String) -> String {
        "ShoppingListItems.\(userID)"
    }

    private static func datesKey(for userID: String) -> String {
        "ShoppingListDates.\(userID)"
    }
}
