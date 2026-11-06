import FirebaseAuth
import FirebaseFirestore

struct UserAuditEvent: Codable, Identifiable {
    @DocumentID var id: String?
    let eventId: String
    let ownerUid: String
    let entityType: String
    let entityId: String
    let action: String
    let eventAt: Date
    let expiresAt: Date
    let schemaVersion: Int
}

enum AuditHistoryError: Error {
    case unauthenticated
    case ownershipMismatch
    case invalidEvent
}

final class AuditHistoryManager {
    private let database = Firestore.firestore()

    func fetchMyEvents(userID: String) async throws -> [UserAuditEvent] {
        guard Auth.auth().currentUser?.uid == userID else {
            throw Auth.auth().currentUser == nil ? AuditHistoryError.unauthenticated : AuditHistoryError.ownershipMismatch
        }

        let collection = database.collection("users").document(userID).collection("auditEvents")
        var query: Query = collection.order(by: "eventAt", descending: true).limit(to: 500)
        var events: [UserAuditEvent] = []

        while true {
            let snapshot = try await query.getDocuments()
            guard Auth.auth().currentUser?.uid == userID else {
                throw AuditHistoryError.ownershipMismatch
            }
            for document in snapshot.documents {
                let event = try document.data(as: UserAuditEvent.self)
                guard event.ownerUid == userID,
                      event.eventId == document.documentID else {
                    throw AuditHistoryError.invalidEvent
                }
                events.append(event)
            }
            guard snapshot.documents.count == 500,
                  let lastDocument = snapshot.documents.last else { break }
            query = collection.order(by: "eventAt", descending: true)
                .limit(to: 500)
                .start(afterDocument: lastDocument)
        }

        return events
    }
}
