import Foundation
import SwiftUI
import SwiftData
#if !targetEnvironment(macCatalyst)
import AlarmKit
import ActivityKit
#endif
import AppIntents

#if !targetEnvironment(macCatalyst)
/// Full-screen task alarms (iOS 26 AlarmKit): a due task takes over the Lock Screen like an alarm clock,
/// with Done and Snooze buttons, and breaks through Silent mode and Focus. Banners stay the default.
struct KeelAlarmMetadata: AlarmMetadata {
    var taskId: String = ""
}

@MainActor
enum TaskAlarms {
    static let globalKey = "tasks.fullScreenAlarms"
    /// On by default, like an alarm-clock reminder: timed tasks take over the screen until you tap Done or Snooze.
    static var globalOn: Bool { UserDefaults.standard.object(forKey: globalKey) as? Bool ?? true }

    /// The task's own choice wins; otherwise the setting.
    static func wanted(_ t: TaskItem) -> Bool { t.useAlarm ?? globalOn }

    static func authorize() async -> Bool {
        switch AlarmManager.shared.authorizationState {
        case .authorized: return true
        case .denied: return false
        default: return ((try? await AlarmManager.shared.requestAuthorization()) ?? .denied) == .authorized
        }
    }

    /// Why the last full-screen alarm couldn't be set (shown in Settings → Tasks), or nil when they work.
    static var problem: String? {
        get { UserDefaults.standard.string(forKey: "tasks.alarm.problem") }
        set { UserDefaults.standard.set(newValue, forKey: "tasks.alarm.problem") }
    }

    /// Sets the full-screen alarm. Returns false if it couldn't (no permission, or the system refused), so the
    /// caller falls back to a Time Sensitive notification: before, a failed alarm meant nothing rang at all.
    @discardableResult
    static func schedule(_ t: TaskItem, at fire: Date) async -> Bool {
        cancel(t)
        let id = t.id, title = t.title                   // read before the wait: the task can be deleted meanwhile
        guard await authorize() else {
            problem = "Full-screen alarms are off for Keel. Turn them on in iPhone Settings → Keel → Alarms."
            return false
        }
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            stopButton: AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark.circle.fill"),
            secondaryButton: AlarmButton(text: "Snooze 10 min", textColor: .white, systemImageName: "zzz"),
            secondaryButtonBehavior: .custom)
        let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                         metadata: KeelAlarmMetadata(taskId: id.uuidString),
                                         tintColor: DS.Palette.accent)
        let config = AlarmManager.AlarmConfiguration<KeelAlarmMetadata>(
            countdownDuration: nil,
            schedule: .fixed(fire),
            attributes: attributes,
            stopIntent: CompleteTaskFromAlarmIntent(taskId: id.uuidString),
            secondaryIntent: SnoozeTaskAlarmIntent(taskId: id.uuidString),
            sound: .default)
        do {
            _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
            problem = nil
            return true
        } catch {
            problem = "iOS didn't accept the alarm (\(error.localizedDescription)). Keel sent a notification instead."
            return false
        }
    }

    static func cancel(_ t: TaskItem) { cancel(id: t.id) }
    static func cancel(id: UUID) { try? AlarmManager.shared.cancel(id: id) }
}

#else
/// Full-screen alarms are an iPhone feature; on Mac, tasks use regular Time Sensitive notifications.
@MainActor
enum TaskAlarms {
    static let globalKey = "tasks.fullScreenAlarms"
    static var globalOn: Bool { false }
    static func wanted(_ t: TaskItem) -> Bool { false }
    static func authorize() async -> Bool { false }
    static var problem: String? { nil }
    @discardableResult static func schedule(_ t: TaskItem, at fire: Date) async -> Bool { false }
    static func cancel(_ t: TaskItem) {}
    static func cancel(id: UUID) {}
}
#endif

#if targetEnvironment(macCatalyst)
typealias KeelAlarmIntent = AppIntent
#else
typealias KeelAlarmIntent = LiveActivityIntent
#endif

/// "Done" on the alarm.
struct CompleteTaskFromAlarmIntent: KeelAlarmIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let isDiscoverable = false
    @Parameter(title: "Task ID") var taskId: String

    init() {}
    init(taskId: String) { self.taskId = taskId }

    @MainActor func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskId) else { return .result() }
        let ctx = KeelStore.container.mainContext
        if let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first {
            TaskActions.setDone(t, true)
            try? ctx.save()
        }
        return .result()
    }
}

/// "Snooze 10 min" on the alarm.
struct SnoozeTaskAlarmIntent: KeelAlarmIntent {
    static let title: LocalizedStringResource = "Snooze Task"
    static let isDiscoverable = false
    @Parameter(title: "Task ID") var taskId: String

    init() {}
    init(taskId: String) { self.taskId = taskId }

    @MainActor func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskId) else { return .result() }
        let ctx = KeelStore.container.mainContext
        if let t = try? ctx.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first {
            await TaskAlarms.schedule(t, at: Date().addingTimeInterval(600))
        }
        return .result()
    }
}
