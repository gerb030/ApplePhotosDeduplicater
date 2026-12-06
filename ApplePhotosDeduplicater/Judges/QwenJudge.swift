import Foundation

/// Local vision model behind an OpenAI-compatible server (llama.cpp's llama-server).
struct QwenJudge: PhotoJudge {
    let baseURL: URL

    init(baseURL: String) throws {
        guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: " /"))) else {
            throw JudgeError.notConfigured("Invalid Qwen server address: \(baseURL)")
        }
        self.baseURL = url
    }

    func judge(_ input: JudgeInput) async throws -> Verdict {
        var content: [[String: Any]] = []
        for (index, jpeg) in input.images.enumerated() {
            content.append(["type": "text", "text": "Image \(index + 1):"])
            content.append([
                "type": "image_url",
                "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()],
            ])
        }
        content.append([
            "type": "text",
            "text": JudgePrompt.question(count: input.images.count, relativeSharpness: input.relativeSharpness),
        ])

        let body: [String: Any] = [
            "model": "local",
            "temperature": 0.1,
            "max_tokens": 400,
            "messages": [
                ["role": "system", "content": JudgePrompt.system],
                ["role": "user", "content": content],
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": ["name": "verdict", "strict": true, "schema": JudgePrompt.schema],
            ],
            // Qwen's thinking mode adds minutes per request without improving this judgement.
            "chat_template_kwargs": ["enable_thinking": false],
        ]

        let response = try await withRetries {
            try await JudgeHTTP.postJSON(baseURL.appendingPathComponent("chat/completions"), body: body, headers: [:])
        }
        guard let choices = response["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String else {
            throw JudgeError.badResponse("no message content")
        }
        return try JudgePrompt.parse(text, imageCount: input.images.count)
    }

    /// Name of the loaded model, to check the server is reachable.
    func ping() async throws -> String {
        let response = try await JudgeHTTP.get(baseURL.appendingPathComponent("models"))
        let models = response["data"] as? [[String: Any]]
        return models?.first?["id"] as? String ?? "unknown model"
    }

    /// The server unloads the model after a while idle; the first request may fail or be slow while it reloads.
    private func withRetries<T>(_ operation: () async throws -> T) async throws -> T {
        var delay: UInt64 = 5
        for attempt in 1...3 {
            do {
                return try await operation()
            } catch let error as JudgeError {
                if case .http(let code, _) = error, code == 503, attempt < 3 {
                    try await Task.sleep(nanoseconds: delay * 1_000_000_000)
                    delay *= 3
                    continue
                }
                throw error
            } catch let error as URLError where attempt < 3 && error.code != .cancelled {
                try await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay *= 3
            }
        }
        return try await operation()
    }
}
