import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

enum AIProvider: String, CaseIterable, Identifiable {
    case apple, anthropic, openai, gemini, ollama
    var id: String { rawValue }
    var title: String {
        switch self {
        case .apple: return "Apple Intelligence (on-device)"
        case .anthropic: return "Anthropic (Claude)"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .ollama: return "Ollama (local)"
        }
    }
    var needsKey: Bool { self == .anthropic || self == .openai || self == .gemini }
    var needsBaseURL: Bool { self == .openai || self == .ollama }
    var defaultModel: String {
        switch self {
        case .apple: return ""
        case .anthropic: return "claude-haiku-4-5-20251001"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.0-flash"
        case .ollama: return "llama3.1"
        }
    }
}

enum AIKind: String, CaseIterable, Identifiable {
    case summarize, smartReply, actionItems
    var id: String { rawValue }
    var title: String {
        switch self {
        case .summarize: return "Summarize"
        case .smartReply: return "Smart reply"
        case .actionItems: return "Action items"
        }
    }
    var icon: String {
        switch self {
        case .summarize: return "text.line.first.and.arrowtriangle.forward"
        case .smartReply: return "arrowshape.turn.up.left"
        case .actionItems: return "checklist"
        }
    }
    var system: String {
        switch self {
        case .summarize:   return "You summarize email threads crisply. No preamble."
        case .smartReply:  return "You draft brief, warm, professional email replies. Output only the reply body — no subject, no quotes, no preamble."
        case .actionItems: return "You extract concrete action items from email. No preamble."
        }
    }
    var instruction: String {
        switch self {
        case .summarize:   return "Summarize this email thread in 2–4 short bullet points."
        case .smartReply:  return "Draft a short reply to the latest message in this thread."
        case .actionItems: return "List the action items / todos in this thread as a short bullet list. If none, say 'No action items.'"
        }
    }
}

/// Provider-agnostic AI assist (Apple on-device, Anthropic, OpenAI, Gemini, Ollama).
enum AIService {
    static func complete(kind: AIKind, content: String, provider: AIProvider,
                         key: String, baseURL: String, model: String) async throws -> String {
        try await run(system: kind.system, prompt: "\(kind.instruction)\n\n---\n\(content)",
                      provider: provider, key: key, baseURL: baseURL, model: model)
    }

    /// Pick exactly one label from `labels` for an email, or nil if none fit. Used by auto-labeling.
    static func classify(content: String, labels: [String], provider: AIProvider,
                         key: String, baseURL: String, model: String) async throws -> String? {
        let list = labels.joined(separator: ", ")
        let system = "You classify emails into exactly one of a fixed set of labels. Reply with ONLY the label, verbatim, or the single word NONE. No punctuation, no explanation."
        let prompt = "Labels: \(list)\n\nPick the one label that best fits this email, or NONE.\n\n---\n\(content)"
        let raw = try await run(system: system, prompt: prompt, provider: provider, key: key, baseURL: baseURL, model: model)
        let ans = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // tolerate the model echoing extra words — match a label as a substring, case-insensitively
        return labels.first { ans.range(of: $0, options: .caseInsensitive) != nil }
    }

    private static func run(system: String, prompt: String, provider: AIProvider,
                            key: String, baseURL: String, model: String) async throws -> String {
        switch provider {
        case .apple:     return try await apple(system: system, prompt: prompt)
        case .anthropic: return try await anthropic(system: system, prompt: prompt, key: key, model: model)
        case .openai:    return try await openAICompatible(system: system, prompt: prompt, key: key, model: model,
                                                           base: baseURL.isEmpty ? "https://api.openai.com" : baseURL, auth: true)
        case .ollama:    return try await openAICompatible(system: system, prompt: prompt, key: "", model: model,
                                                           base: baseURL.isEmpty ? "http://localhost:11434" : baseURL, auth: false, ollama: true)
        case .gemini:    return try await gemini(system: system, prompt: prompt, key: key, model: model)
        }
    }

    // ── Apple Intelligence (on-device, no key) ────────────────────────────
    static func apple(system: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                let session = LanguageModelSession(instructions: system)
                let resp = try await session.respond(to: prompt)
                return resp.content
            case .unavailable(let reason):
                throw err("Apple Intelligence unavailable (\(reason))")
            }
        }
        #endif
        throw err("Apple Intelligence requires macOS 26+ with Apple Intelligence enabled")
    }

    // ── Anthropic ─────────────────────────────────────────────────────────
    static func anthropic(system: String, prompt: String, key: String, model: String) async throws -> String {
        guard !key.isEmpty else { throw err("add an Anthropic API key") }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": model, "max_tokens": 1024, "system": system,
                                   "messages": [["role": "user", "content": prompt]]]
        let data = try await send(req, body)
        struct R: Decodable { let content: [B]; struct B: Decodable { let text: String? } }
        return text((try? JSONDecoder().decode(R.self, from: data))?.content.compactMap(\.text).joined(separator: "\n"))
    }

    // ── OpenAI / Ollama (chat/completions or ollama chat) ─────────────────
    static func openAICompatible(system: String, prompt: String, key: String, model: String,
                                 base: String, auth: Bool, ollama: Bool = false) async throws -> String {
        let path = ollama ? "/api/chat" : "/v1/chat/completions"
        guard let url = URL(string: base + path) else { throw err("invalid base URL") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if auth { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["model": model, "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]
        if ollama { body["stream"] = false }
        let data = try await send(req, body)
        if ollama {
            struct R: Decodable { let message: M?; struct M: Decodable { let content: String? } }
            return text((try? JSONDecoder().decode(R.self, from: data))?.message?.content)
        }
        struct R: Decodable { let choices: [C]; struct C: Decodable { let message: M; struct M: Decodable { let content: String? } } }
        return text((try? JSONDecoder().decode(R.self, from: data))?.choices.first?.message.content)
    }

    // ── Gemini ────────────────────────────────────────────────────────────
    static func gemini(system: String, prompt: String, key: String, model: String) async throws -> String {
        guard !key.isEmpty else { throw err("add a Gemini API key") }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else { throw err("invalid Gemini model") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")   // key in a header, not the URL (URLs get logged/cached)
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": system]]],
            "contents": [["parts": [["text": prompt]]]],
        ]
        let data = try await send(req, body)
        struct R: Decodable { let candidates: [C]?; struct C: Decodable { let content: Ct?; struct Ct: Decodable { let parts: [P]?; struct P: Decodable { let text: String? } } } }
        let t = (try? JSONDecoder().decode(R.self, from: data))?.candidates?.first?.content?.parts?.compactMap(\.text).joined(separator: "\n")
        return text(t)
    }

    // ── helpers ───────────────────────────────────────────────────────────
    private static func send(_ req: URLRequest, _ body: [String: Any]) async throws -> Data {
        var req = req
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw err(String(data: data, encoding: .utf8) ?? "request failed")
        }
        return data
    }
    private static func text(_ s: String?) -> String {
        let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "(no response)" : t
    }
    private static func err(_ m: String) -> Error { NSError(domain: "ai", code: 0, userInfo: [NSLocalizedDescriptionKey: m]) }
}
