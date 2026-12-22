//
//  MealPlannerManager.swift
//  RecipePlannerIOS
//
//  Created by Dominika Sieńko on 19/11/2025.
//

import Foundation
import FirebaseFirestore
import FirebaseAuth
import Observation

enum MealPlanMutationError: LocalizedError {
    case unauthenticated
    case invalidEntry
    case ownershipMismatch
    case missingEntryIdentifier
    case recipeUnavailable
    case plannedMealNotFound
    case assignmentIdentifierConflict

    var errorDescription: String? {
        switch self {
        case .unauthenticated: "You must be signed in to change the meal plan."
        case .invalidEntry: "The planned meal contains invalid information."
        case .ownershipMismatch: "You can only change meals in your own plan."
        case .missingEntryIdentifier: "The planned meal could not be identified."
        case .recipeUnavailable: "That saved recipe is no longer available in your account. Choose another recipe and try again."
        case .plannedMealNotFound: "This planned meal no longer exists. Refresh the calendar and try again."
        case .assignmentIdentifierConflict: "This meal assignment identifier is already in use. Reopen the planner and try again."
        }
    }
}

@Observable
class MealPlannerManager {
    private let db = Firestore.firestore()
    private var listenerRegistration: ListenerRegistration?
    
    var allMealPlanEntries: [MealPlanEntry] = []
    private(set) var entriesRevision = 0
    private(set) var listenerError: String?
    
    private let userId: String
    
    init(userId: String) {
        self.userId = userId
        startListeningForEntries()
    }
    
    deinit {
        stopListening()
    }
    
// MARK:  --- METODY FIRESTORE ---
    
    /// Rozpoczyna nasłuchiwanie zmian w planie posiłków dla użytkownika.
    func startListeningForEntries() {
        listenerRegistration?.remove()
        
        let collectionRef = db.collection("users").document(userId)
            .collection("mealPlan")
        
        listenerRegistration = collectionRef.addSnapshotListener { [weak self] snapshot, error in
            guard let self = self else { return }
            
            if let error = error {
                self.listenerError = error.localizedDescription
                return
            }
            
            guard let documents = snapshot?.documents else {
                print("No files in mealPlan.")
                return
            }
            
            // Mapowanie i sortowanie wpisów
            var hasInvalidDocuments = false
            let fetchedEntries = documents.compactMap { doc -> MealPlanEntry? in
                do {
                    return try doc.data(as: MealPlanEntry.self)
                } catch {
                    hasInvalidDocuments = true
                    return nil
                }
            }
            
            let sortedEntries = fetchedEntries.sorted { entry1, entry2 in
                if entry1.date.isSameDay(as: entry2.date) {
                    let mealOrder = AppOptionCatalog.mealTypes.map(\.id)
                    let firstIndex = mealOrder.firstIndex(of: entry1.canonicalMealType) ?? 0
                    let secondIndex = mealOrder.firstIndex(of: entry2.canonicalMealType) ?? 0
                    return firstIndex < secondIndex
                }
                return entry1.date.timeIntervalSinceReferenceDate < entry2.date.timeIntervalSinceReferenceDate
            }
            let didFindInvalidDocuments = hasInvalidDocuments
            
            DispatchQueue.main.async {
                self.allMealPlanEntries = sortedEntries
                self.entriesRevision += 1
                self.listenerError = didFindInvalidDocuments
                    ? MealPlanMutationError.invalidEntry.localizedDescription
                    : nil
            }
        }
    }
    
    /// Dodaje nowy wpis do planu posiłków.
    func addMealPlanEntry(entry: MealPlanEntry) async throws {
        try Self.validate(entry: entry, authenticatedUserID: Auth.auth().currentUser?.uid)
        guard entry.userId == userId else { throw MealPlanMutationError.ownershipMismatch }

        let collectionRef = db.collection("users").document(userId)
            .collection("mealPlan")
        let document: DocumentReference
        if let entryID = entry.id {
            document = collectionRef.document(entryID)
            let existing = try await document.getDocument()
            if existing.exists {
                guard let saved = try? existing.data(as: MealPlanEntry.self),
                      saved.userId == userId,
                      Calendar.current.isDate(saved.date, inSameDayAs: entry.date),
                      saved.canonicalMealType == entry.canonicalMealType,
                      saved.recipeId == entry.recipeId,
                      saved.plannedServings == entry.plannedServings else {
                    throw MealPlanMutationError.assignmentIdentifierConflict
                }
                await MainActor.run {
                    self.upsert(saved)
                    self.listenerError = nil
                }
                return
            }
        } else {
            document = collectionRef.document()
        }
        let recipe = try await verifiedRecipe(withID: entry.recipeId)
        var storedEntry = entry
        storedEntry.recipeName = recipe.name
        storedEntry.id = document.documentID
        storedEntry.createdAt = Date()
        storedEntry.updatedAt = Date()
        let data = try Firestore.Encoder().encode(storedEntry)
        var write = data
        write["createdAt"] = FieldValue.serverTimestamp()
        write["updatedAt"] = FieldValue.serverTimestamp()
        try await document.setData(write)

        await MainActor.run {
            self.upsert(storedEntry)
            self.listenerError = nil
        }
    }

    /// Updates the existing Firestore document so each planned meal keeps its own stable ID.
    func updateMealPlanEntry(entry: MealPlanEntry) async throws {
        try Self.validate(entry: entry, authenticatedUserID: Auth.auth().currentUser?.uid)
        guard entry.userId == userId else { throw MealPlanMutationError.ownershipMismatch }
        guard let entryID = entry.id, !entryID.isEmpty, !entryID.contains("/") else {
            throw MealPlanMutationError.missingEntryIdentifier
        }

        let document = db.collection("users").document(userId)
            .collection("mealPlan").document(entryID)
        let snapshot = try await document.getDocument()
        guard snapshot.exists else { throw MealPlanMutationError.plannedMealNotFound }
        guard snapshot.data()?["userId"] as? String == userId else {
            throw MealPlanMutationError.ownershipMismatch
        }

        var storedEntry = entry
        if entry.recipeId != snapshot.data()?["recipeId"] as? String {
            let recipe = try await verifiedRecipe(withID: entry.recipeId)
            storedEntry.recipeName = recipe.name
        }
        var write: [String: Any] = [
            "userId": userId,
            "date": Timestamp(date: storedEntry.date),
            "mealType": storedEntry.canonicalMealType,
            "recipeId": storedEntry.recipeId,
            "recipeName": storedEntry.recipeName,
            "plannedServings": storedEntry.plannedServings,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        if snapshot.data()?["createdAt"] == nil {
            write["createdAt"] = FieldValue.serverTimestamp()
        }
        try await document.setData(write, merge: true)

        storedEntry.updatedAt = Date()
        await MainActor.run {
            self.upsert(storedEntry)
            self.listenerError = nil
        }
    }

    static func validate(entry: MealPlanEntry, authenticatedUserID: String?) throws {
        guard let authenticatedUserID, !authenticatedUserID.isEmpty else {
            throw MealPlanMutationError.unauthenticated
        }
        guard authenticatedUserID == entry.userId else {
            throw MealPlanMutationError.ownershipMismatch
        }
        guard !entry.recipeId.isEmpty,
              entry.recipeId.count <= 200,
              !entry.recipeId.contains("/"),
              entry.id.map({ !$0.isEmpty && $0.count <= 200 && !$0.contains("/") }) ?? true,
              !entry.recipeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              entry.recipeName.count <= 160,
              (1...20).contains(entry.plannedServings),
              AppOptionCatalog.contains(entry.canonicalMealType, in: AppOptionCatalog.mealTypes),
              entry.date.timeIntervalSince1970.isFinite else {
            throw MealPlanMutationError.invalidEntry
        }
    }

    static func makeEntry(
        recipe: Recipe,
        userID: String,
        date: Date,
        mealType: String,
        plannedServings: Int = MealPlanEntry.defaultPlannedServings,
        calendar: Calendar = .current
    ) throws -> MealPlanEntry {
        guard let recipeID = recipe.id, !recipeID.isEmpty else {
            throw MealPlanMutationError.invalidEntry
        }
        guard recipe.userId == userID else {
            throw MealPlanMutationError.ownershipMismatch
        }

        var entry = MealPlanEntry(
            userId: userID,
            date: date,
            mealType: mealType,
            recipeId: recipeID,
            recipeName: recipe.name,
            plannedServings: plannedServings
        )
        entry.date = calendar.startOfDay(for: date)
        try validate(entry: entry, authenticatedUserID: userID)
        return entry
    }

    private func verifiedRecipe(withID recipeID: String) async throws -> Recipe {
        guard Auth.auth().currentUser?.uid == userId else {
            throw Auth.auth().currentUser == nil
                ? MealPlanMutationError.unauthenticated
                : MealPlanMutationError.ownershipMismatch
        }
        let snapshot = try await db.collection("recipes").document(recipeID).getDocument()
        guard snapshot.exists,
              let recipe = try? snapshot.data(as: Recipe.self),
              recipe.userId == userId else {
            throw MealPlanMutationError.recipeUnavailable
        }
        guard Auth.auth().currentUser?.uid == userId else {
            throw MealPlanMutationError.ownershipMismatch
        }
        return recipe
    }

    @MainActor
    private func upsert(_ entry: MealPlanEntry) {
        if let index = allMealPlanEntries.firstIndex(where: { $0.id == entry.id }) {
            allMealPlanEntries[index] = entry
        } else {
            allMealPlanEntries.append(entry)
        }
        allMealPlanEntries.sort { lhs, rhs in
            if lhs.date.isSameDay(as: rhs.date) {
                let order = AppOptionCatalog.mealTypes.map(\.id)
                return (order.firstIndex(of: lhs.canonicalMealType) ?? 0)
                    < (order.firstIndex(of: rhs.canonicalMealType) ?? 0)
            }
            return lhs.date < rhs.date
        }
    }
    
    /// Usuwa wpis z planu posiłków na podstawie ID.
    func deleteMealPlanEntry(entryId: String) async throws {
        guard Auth.auth().currentUser?.uid == userId else {
            throw Auth.auth().currentUser == nil
                ? MealPlanMutationError.unauthenticated
                : MealPlanMutationError.ownershipMismatch
        }
        guard !entryId.isEmpty, !entryId.contains("/") else {
            throw MealPlanMutationError.missingEntryIdentifier
        }

        try await db.collection("users").document(userId)
            .collection("mealPlan")
            .document(entryId)
            .delete()

        await MainActor.run {
            self.allMealPlanEntries.removeAll { $0.id == entryId }
            self.listenerError = nil
        }
    }
    
    /// Usuwa wszystkie wpisy planu posiłków użytkownika.
    func deleteAllMealPlanEntries() async throws {
        guard Auth.auth().currentUser?.uid == userId else {
            throw NSError(domain: "MealPlannerManagerError", code: 403)
        }

        let collectionRef = db.collection("users").document(userId)
            .collection("mealPlan")
        let snapshot = try await collectionRef.getDocuments()

        for start in stride(from: 0, to: snapshot.documents.count, by: 450) {
            let batch = db.batch()
            for document in snapshot.documents[start..<min(start + 450, snapshot.documents.count)] {
                batch.deleteDocument(document.reference)
            }
            try await batch.commit()
        }

        await MainActor.run { self.allMealPlanEntries = [] }
    }
    
    /// Pomocnicza funkcja do filtrowania posiłków na dany dzień
    func entriesForDay(_ date: Date) -> [MealPlanEntry] {
        return allMealPlanEntries.filter { $0.date.isSameDay(as: date) }
    }

    func entries(in range: MealPlanningDateRange, calendar: Calendar = .current) -> [MealPlanEntry] {
        MealPlanningCalendar.entries(allMealPlanEntries, in: range, calendar: calendar)
    }
    
    func stopListening() {
        listenerRegistration?.remove()
        listenerRegistration = nil
        print("MealPlannerManager: Monitoring has been suspended.")
    }

    func clearLocalData() {
        stopListening()
        allMealPlanEntries = []
    }
}
