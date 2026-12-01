import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writing tools in the keyboard itself, in any app: fix grammar, shorter, friendlier, more professional, translate.
/// Runs on Apple Intelligence on this iPhone (no trip to Keel, nothing leaves the phone). Works on the selected text,
/// or the paragraph you're writing.
enum KeyboardAI {
    enum Mode: Hashable {
        case fix, shorter, friendlier, professional, translate(String)
        var title: String {
            switch self {
            case .fix: "Fix grammar & spelling"; case .shorter: "Make it shorter"; case .friendlier: "Make it friendlier"
            case .professional: "Make it professional"; case .translate(let l): "Translate to \(l)"
            }
        }
        var icon: String {
            switch self {
            case .fix: "checkmark.seal"; case .shorter: "arrow.down.right.and.arrow.up.left"; case .friendlier: "face.smiling"
            case .professional: "briefcase"; case .translate: "globe"
            }
        }
        var instruction: String {
            switch self {
            case .fix: "Fix spelling, grammar and punctuation only. Keep the wording, tone and meaning exactly."
            case .shorter: "Make it shorter and clearer. Keep every fact, name, date and the writer's voice."
            case .friendlier: "Make it warmer and friendlier, still natural and sincere. Keep every fact."
            case .professional: "Make it polished and professional, concise and courteous. Keep every fact."
            case .translate(let l): "Translate it into \(l). Keep names, numbers and tone."
            }
        }
    }
    static let languages = ["Spanish", "French", "German", "Portuguese", "Italian", "English", "Chinese", "Japanese", "Korean"]

    static var available: Bool {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    static func rewrite(_ text: String, _ mode: Mode) async -> String? {
        #if canImport(FoundationModels)
        guard available, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let s = LanguageModelSession(instructions: "You rewrite text the user typed. \(mode.instruction) Reply with only the rewritten text, nothing else.")
        guard let out = try? await s.respond(to: text).content.trimmingCharacters(in: .whitespacesAndNewlines), !out.isEmpty else { return nil }
        return out
        #else
        return nil
        #endif
    }
}
