import Foundation

nonisolated enum AnthropicError: LocalizedError {
    case missingAPIKey
    case invalidResponse
    case http(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Add your Anthropic API key in Settings to start chatting."
        case .invalidResponse:
            return "Received an unexpected response from the API."
        case .http(let status, let message):
            switch status {
            case 401: return "Your API key was rejected (401). Check it in Settings."
            case 429: return "Rate limited by the API (429). Try again in a moment.\n\(message)"
            case 529: return "The API is overloaded right now (529). Try again shortly."
            default: return "API error \(status): \(message)"
            }
        }
    }
}

/// Minimal client for the Claude Messages API (there's no official Swift SDK, so this uses raw HTTPS).
nonisolated struct AnthropicClient {
    let apiKey: String
    let model: CoachModel
    let effort: ResponseEffort

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")

    func createMessage(system: String, tools: [JSONValue] = [], messages: [JSONValue], maxTokens: Int = 16000) async throws -> JSONValue {
        guard let endpoint = Self.endpoint else { throw AnthropicError.invalidResponse }

        var body: [String: JSONValue] = [
            "model": .string(model.rawValue),
            "max_tokens": .number(Double(maxTokens)),
            "system": .string(system),
            "messages": .array(messages),
            "output_config": ["effort": .string(effort.rawValue)],
            // Automatic prompt caching of the stable prefix (system prompt, tools, earlier turns).
            "cache_control": ["type": "ephemeral"],
        ]
        if !tools.isEmpty { body["tools"] = .array(tools) }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if model.supportsFallback {
            // If a safety classifier declines a request, let the API retry it on its recommended fallback model.
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        request.httpBody = try JSONValue.object(body).encoded()

        // Retry transient failures (rate limits, overload, server errors) with a short backoff.
        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AnthropicError.invalidResponse }

            if (200..<300).contains(http.statusCode) {
                return try JSONValue.decode(data)
            }

            let message = (try? JSONValue.decode(data))?["error"]?["message"]?.string
                ?? String(data: data, encoding: .utf8)
                ?? "Unknown error"
            let retryable = [408, 429, 500, 502, 503, 504, 529].contains(http.statusCode)
            if retryable && attempt < maxAttempts {
                try await Task.sleep(for: .seconds(Double(attempt) * 2))
                continue
            }
            throw AnthropicError.http(status: http.statusCode, message: message)
        }
        throw AnthropicError.invalidResponse
    }

    /// Concatenates the text blocks of a response.
    static func text(of response: JSONValue) -> String {
        (response["content"]?.array ?? [])
            .filter { $0["type"]?.string == "text" }
            .compactMap { $0["text"]?.string }
            .joined(separator: "\n\n")
    }
}
