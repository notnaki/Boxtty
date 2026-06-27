import Foundation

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

/// Minimal Anthropic Messages API client for the in-app AI assist.
enum AIService {
    static let defaultModel = "claude-haiku-4-5-20251001"

    static func complete(kind: AIKind, content: String, key: String, model: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": kind.system,
            "messages": [["role": "user", "content": "\(kind.instruction)\n\n---\n\(content)"]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            let msg = String(data: data, encoding: .utf8) ?? "request failed"
            throw NSError(domain: "ai", code: (resp as? HTTPURLResponse)?.statusCode ?? 0,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        struct R: Decodable { let content: [Block]; struct Block: Decodable { let text: String? } }
        let r = try JSONDecoder().decode(R.self, from: data)
        let text = r.content.compactMap(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "(no response)" : text
    }
}
