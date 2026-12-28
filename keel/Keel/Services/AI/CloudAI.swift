import Foundation

/// Calls Claude through the Keel backend (backend/ — it holds the Anthropic API key, enforces
/// per-user quotas, and picks the model). The app never ships an API key.
@MainActor
final class CloudAI {
    enum CloudError: Error { case notConfigured, http(Int), refused, badOutput }

    private struct Envelope<U: Decodable>: Decodable { let stop_reason: String; let json: U? }

    /// `task` tells the backend which model/effort to use (see backend/src/ai.ts ROUTES).
    func call<T: Decodable>(task: String, system: String, user: String, schema: [String: Any], as: T.Type) async throws -> T {
        try PrivateMode.allowSending()
        // Bring-your-own-key provider (Claude, ChatGPT, Gemini) chosen in Settings → AI & Privacy.
        if DirectAI.isConfigured {
            let data = try await DirectAI.json(task: task, system: system, user: user, schema: schema)
            return try JSONDecoder().decode(T.self, from: data)
        }
        // Optional Keel server; when neither is set up, fail fast so AIRouter uses Apple Intelligence.
        guard let endpoint = KeelServer.endpoint("v1/messages"), KeelServer.serverClaude else { throw CloudError.notConfigured }
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = KeychainStore.read("keel.session") { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "task": task, "system": system, "user": user, "schema": schema,
        ] as [String: Any])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            AIProblem.note(code, String(decoding: data, as: UTF8.self))
            throw CloudError.http(code)
        }
        AIProblem.answered()
        // Backend returns {"stop_reason": "...", "json": {...}}
        let env = try JSONDecoder().decode(Envelope<T>.self, from: data)
        if env.stop_reason == "refusal" { throw CloudError.refused }
        guard let out = env.json else { throw CloudError.badOutput }
        return out
    }

    func triage(_ e: EmailMessage) async throws -> TriageResult {
        try await call(task: "triage",
                       system: "Classify the email for a busy professional with ADHD. Be decisive.",
                       user: "From: \(e.fromName) <\(e.from)>\nSubject: \(e.subject)\n\n\(e.bodyPlain.prefix(8_000))",
                       schema: Schemas.triage, as: TriageResult.self)
    }

    func summarize(_ text: String) async throws -> String {
        struct S: Decodable { let summary: String }
        return try await call(task: "summarize", system: "Summarize in at most 3 short bullets.",
                              user: text, schema: Schemas.summary, as: S.self).summary
    }

    func planDay(_ c: DayContext) async throws -> DayPlan {
        let ctx = String(data: try JSONEncoder().encode(c), encoding: .utf8) ?? "{}"
        return try await call(task: "plan_day", system: Prompts.planner, user: ctx, schema: Schemas.dayPlan, as: DayPlan.self)
    }

    func draftReply(_ e: EmailMessage, intent: String) async throws -> String {
        struct D: Decodable { let body: String }
        let style = WritingStyle.instruction
        return try await call(task: "draft_reply",
                              system: "Write a concise reply in the user's voice. Body only. " + style,
                              user: "Original from \(e.fromName):\n\(e.bodyPlain.prefix(10_000))\n\nIntent: \(intent)",
                              schema: Schemas.draft, as: D.self).body
    }

    func extractPromises(body: String, sentAt: Date) async throws -> [PromiseCandidate] {
        struct R: Decodable { let promises: [PromiseCandidate] }
        return try await call(task: "promises", system: OnDeviceAI.promiseInstructions,
                              user: "Sent on \(sentAt.ISO8601Format())\n\n\(body.prefix(8_000))",
                              schema: Schemas.promises, as: R.self).promises
    }

    func breakDown(_ task: String, minutesAvailable: Int?) async throws -> [MicroStep] {
        struct R: Decodable { struct Step: Decodable { let text: String; let minutes: Int }; let steps: [Step] }
        let r = try await call(task: "break_down", system: Prompts.breakdown,
                               user: "Task: \(task)\nTime I have: \(minutesAvailable.map { "\($0) min" } ?? "unknown")",
                               schema: Schemas.steps, as: R.self)
        return r.steps.map { MicroStep(text: $0.text, minutes: $0.minutes) }
    }
}

enum Prompts {
    static let planner = """
    You plan the rest of the user's day. They have ADHD: protect one long focus block, put the \
    hardest task where their energy is highest (usually late morning), batch email into two short \
    windows, add 5-minute transition buffers before meetings, include their habit stacks at their \
    anchors, and end with a shutdown ritual. Max 3 "top three" outcomes. Never overlap fixed events. \
    Be realistic: plan at most 70% of free time.
    """
    static let breakdown = """
    Break the task into 3-8 concrete physical next actions, each 2-10 minutes. The first step must \
    be laughably easy to start (e.g. "Open the doc"). Use verbs. No vague steps like "work on".
    """
}

/// JSON Schemas for structured outputs (output_config.format on the backend).
enum Schemas {
    static let categories = TriageCategory.allCases.map(\.rawValue)
    static let triage: [String: Any] = [
        "type": "object", "additionalProperties": false,
        "required": ["category", "priority", "summary", "taskTitle", "dueDateISO"],
        "properties": [
            "category": ["type": "string", "enum": categories],
            "priority": ["type": "number"],
            "summary": ["type": "string"],
            "taskTitle": ["type": ["string", "null"]],
            "dueDateISO": ["type": ["string", "null"]],
        ],
    ]
    static let summary: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["summary"],
        "properties": ["summary": ["type": "string"]],
    ]
    static let draft: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["body"],
        "properties": ["body": ["type": "string"]],
    ]
    static let steps: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["steps"],
        "properties": ["steps": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["text", "minutes"],
            "properties": ["text": ["type": "string"], "minutes": ["type": "integer"]],
        ]]],
    ]
    static let promises: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["promises"],
        "properties": ["promises": ["type": "array", "items": [
            "type": "object", "additionalProperties": false, "required": ["promise", "quote", "dueDateISO"],
            "properties": [
                "promise": ["type": "string"], "quote": ["type": "string"],
                "dueDateISO": ["type": ["string", "null"]],
            ],
        ]]],
    ]
    static let dayPlan: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["headline", "blocks", "topThree"],
        "properties": [
            "headline": ["type": "string"],
            "topThree": ["type": "array", "items": ["type": "string"]],
            "blocks": ["type": "array", "items": [
                "type": "object", "additionalProperties": false,
                "required": ["start", "end", "title", "kind"],
                "properties": [
                    "start": ["type": "string"], "end": ["type": "string"], "title": ["type": "string"],
                    "kind": ["type": "string", "enum": ["focus", "meeting", "email", "habit", "break", "shutdown"]],
                ],
            ]],
        ],
    ]
}

// MARK: - Meeting notes

struct CloudMeetingNotes: Decodable {
    struct Topic: Decodable { let title: String; let points: [String] }
    struct Action: Decodable { let task: String; let owner: String; let due: String }
    let summary: String
    let topics: [Topic]
    let decisions: [String]
    let actions: [Action]
    let questions: [String]
    let enhancedNotes: [String]
}

extension CloudAI {
    /// The whole meeting in one pass: summary, topics, decisions, action items with owners, open questions, your notes filled in.
    func meetingNotes(system: String, user: String) async throws -> CloudMeetingNotes {
        try await call(task: "meeting_notes", system: system, user: user, schema: Schemas.meetingNotes, as: CloudMeetingNotes.self)
    }

    /// A short, direct answer that follows the prompt's own instructions.
    func answer(_ prompt: String) async throws -> String {
        struct A: Decodable { let summary: String }
        return try await call(task: "answer", system: "Follow the request exactly. Reply in plain sentences.", user: prompt,
                              schema: Schemas.summary, as: A.self).summary
    }
}

extension Schemas {
    static let meetingNotes: [String: Any] = {
        let strings: [String: Any] = ["type": "array", "items": ["type": "string"]]
        return [
            "type": "object", "additionalProperties": false,
            "required": ["summary", "topics", "decisions", "actions", "questions", "enhancedNotes"],
            "properties": [
                "summary": ["type": "string", "description": "3 to 5 sentences: the purpose, the outcome, and what happens next"],
                "topics": ["type": "array", "description": "Key discussion points in the order they came up", "items": [
                    "type": "object", "additionalProperties": false, "required": ["title", "points"],
                    "properties": ["title": ["type": "string"], "points": strings],
                ]],
                "decisions": strings,
                "actions": ["type": "array", "items": [
                    "type": "object", "additionalProperties": false, "required": ["task", "owner", "due"],
                    "properties": [
                        "task": ["type": "string", "description": "Starts with a verb"],
                        "owner": ["type": "string", "description": "Who will do it, or empty"],
                        "due": ["type": "string", "description": "YYYY-MM-DD if a date was said, else empty"],
                    ],
                ]],
                "questions": strings,
                "enhancedNotes": strings,
            ],
        ]
    }()
}

// MARK: - Reorganize notes

struct CloudReorganize: Decodable {
    struct Workspace: Decodable { let name: String; let emoji: String; let folders: [String] }
    struct Assignment: Decodable { let index: Int; let workspace: String; let folder: String }
    let workspaces: [Workspace]
    let assignments: [Assignment]
}

extension CloudAI {
    /// Designs workspaces and folders for a set of notes and places each one (by its number in the list).
    func reorganize(system: String, user: String) async throws -> CloudReorganize {
        try await call(task: "reorganize_notes", system: system, user: user, schema: Schemas.reorganize, as: CloudReorganize.self)
    }
}

extension Schemas {
    static let reorganize: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["workspaces", "assignments"],
        "properties": [
            "workspaces": ["type": "array", "items": [
                "type": "object", "additionalProperties": false, "required": ["name", "emoji", "folders"],
                "properties": [
                    "name": ["type": "string"],
                    "emoji": ["type": "string"],
                    "folders": ["type": "array", "items": ["type": "string"]],
                ],
            ]],
            "assignments": ["type": "array", "description": "One entry for every note, by its number", "items": [
                "type": "object", "additionalProperties": false, "required": ["index", "workspace", "folder"],
                "properties": [
                    "index": ["type": "integer"],
                    "workspace": ["type": "string"],
                    "folder": ["type": "string"],
                ],
            ]],
        ],
    ]
}
