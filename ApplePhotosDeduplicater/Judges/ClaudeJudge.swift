import Foundation

/// Claude through the Claude API (Messages endpoint). Billed per use; needs an API key from console.anthropic.com.
/// Swift has no official Anthropic SDK, so this calls the HTTP API directly.
struct ClaudeJudge: PhotoJudge {
    let model: String
    let apiKey: String

    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"

    init(model: String, apiKey: String?) throws {
        guard let apiKey, !apiKey.isEmpty else {
            throw JudgeError.notConfigured("No Claude API key. Add one in Settings › Models.")
        }
        self.model = model
        self.apiKey = apiKey
    }

    func judge(_ input: JudgeInput) async throws -> Verdict {
        var content: [[String: Any]] = []
        for (index, jpeg) in input.images.enumerated() {
            content.append(["type": "text", "text": "Image \(index + 1):"])
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()],
            ])
        }
        content.append([
            "type": "text",
            "text": JudgePrompt.question(count: input.images.count, relativeSharpness: input.relativeSharpness),
        ])

        var body: [String: Any] = [
            "model": model,
            "max_tokens": 4000,
            "system": JudgePrompt.system,
            "messages": [["role": "user", "content": content]],
            "output_config": [
                // A short visual judgement: low effort keeps it fast and cheap.
                "effort": "low",
                "format": ["type": "json_schema", "schema": JudgePrompt.schema],
            ],
        ]
        var headers = ["x-api-key": apiKey, "anthropic-version": Self.apiVersion]
        if model == "claude-sonnet-5-5" {
            // If a safety classifier declines, the API retries on a suitable fallback model in the same call.
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
            body["fallbacks"] = "default"
        }

        let response = try await JudgeHTTP.postJSON(Self.endpoint, body: body, headers: headers)
        if response["stop_reason"] as? String == "refusal" { throw JudgeError.refused }
        let blocks = response["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String else {
            throw JudgeError.badResponse("no text in the answer")
        }
        return try JudgePrompt.parse(text, imageCount: input.images.count)
    }

    /// Checks the key and model with a free models lookup.
    func ping() async throws -> String {
        let url = URL(string: "https://api.anthropic.com/v1/models/\(model)")!
        let response = try await JudgeHTTP.get(url, headers: ["x-api-key": apiKey, "anthropic-version": Self.apiVersion])
        return response["display_name"] as? String ?? model
    }
}
