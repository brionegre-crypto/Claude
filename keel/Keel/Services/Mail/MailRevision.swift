import Foundation
import SwiftData
import Observation

/// Goes up by one whenever an email is saved (read, archived, pinned, flagged, new or deleted), on any device sync
/// or on this iPhone, so screens can tell "mail changed" without reading every email.
@MainActor @Observable
final class MailRevision {
    static let shared = MailRevision()
    private(set) var value = 0
    /// The same for notes and pages (any note saved: edited, moved to a folder, pinned, new or deleted).
    private(set) var notes = 0
    /// And tasks (any task saved: done, moved, tagged, pinned, new or deleted).
    private(set) var tasks = 0
    func bump() { value &+= 1 }
    func bumpNotes() { notes &+= 1 }
    func bumpTasks() { tasks &+= 1 }

    nonisolated static func startListening() {
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
            let ids = keys.flatMap { (note.userInfo?[$0.rawValue] as? [PersistentIdentifier]) ?? [] }
            let mail = ids.contains { $0.entityName == "EmailMessage" }, notes = ids.contains { $0.entityName == "Note" }
            let tasks = ids.contains { $0.entityName == "TaskItem" }
            guard mail || notes || tasks else { return }
            Task { @MainActor in
                if mail { MailRevision.shared.bump() }
                if notes { MailRevision.shared.bumpNotes() }
                if tasks { MailRevision.shared.bumpTasks() }
            }
        }
    }
}
