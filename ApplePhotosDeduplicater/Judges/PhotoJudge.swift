import Foundation

/// What a judge receives for one group.
struct JudgeInput: Sendable {
    /// JPEG data, in the order shown to the model (image 1, image 2, ...).
    let images: [Data]
    /// Measured sharpness per image, scaled so the sharpest is 100.
    let relativeSharpness: [Int]
}

/// Picks the photo to keep from a group.
protocol PhotoJudge: Sendable {
    func judge(_ input: JudgeInput) async throws -> Verdict
}

enum JudgeError: LocalizedError {
    case notConfigured(String)
    case http(Int, String)
    case badResponse(String)
    case refused

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message): message
        case .http(let code, let message): "HTTP \(code): \(message)"
        case .badResponse(let message): "Unexpected answer: \(message)"
        case .refused: "The model declined to answer."
        }
    }
}

/// The instructions and answer format shared by every model, so their answers are comparable.
enum JudgePrompt {
    static let system = """
    You help clean up a photo library by finding near-duplicate shots: photos taken seconds apart so the \
    photographer could pick the best one. You judge sharpness above everything else.
    """

    static func question(count: Int, relativeSharpness: [Int]) -> String {
        let hints = relativeSharpness.enumerated().map { "image \($0.offset + 1): \($0.element)" }.joined(separator: ", ")
        return """
        These \(count) photos were taken within seconds of each other.
        1. same_scene: true if they are near-duplicates of the same moment (same subject and viewpoint, only small \
        changes). False if they show clearly different subjects or scenes.
        2. Inspect every image closely for motion blur, camera shake and missed focus on the main subject. List \
        those images in blurry.
        3. best: the number of the single photo to keep. Pick the sharpest one. Only when photos are about equally \
        sharp, prefer open eyes, better expressions, framing and exposure.
        4. reason: at most 20 words, mention sharpness.
        A measured sharpness score (sharpest = 100) is a hint only; trust what you see, for example when the \
        background is sharp but the subject is blurred: \(hints).
        """
    }

    /// JSON schema of `Verdict`.
    static var schema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "same_scene": ["type": "boolean"],
                "best": ["type": "integer"],
                "blurry": ["type": "array", "items": ["type": "integer"]],
                "reason": ["type": "string"],
            ],
            "required": ["same_scene", "best", "blurry", "reason"],
            "additionalProperties": false,
        ]
    }

    /// Decodes a model's JSON answer and checks the indexes are in range.
    static func parse(_ text: String, imageCount: Int) throws -> Verdict {
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Tolerate a model wrapping the JSON in prose or a code fence.
        if let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}") {
            json = String(json[start...end])
        }
        guard let data = json.data(using: .utf8),
              var verdict = try? JSONDecoder().decode(Verdict.self, from: data) else {
            throw JudgeError.badResponse(String(text.prefix(200)))
        }
        guard (1...imageCount).contains(verdict.best) else {
            throw JudgeError.badResponse("best = \(verdict.best), but there are \(imageCount) images")
        }
        verdict.blurry = verdict.blurry.filter { (1...imageCount).contains($0) }
        return verdict
    }
}

/// No model: keep the photo with the highest measured sharpness.
struct AppleSharpnessJudge: PhotoJudge {
    func judge(_ input: JudgeInput) async throws -> Verdict {
        let best = input.relativeSharpness.enumerated().max { $0.element < $1.element }?.offset ?? 0
        let blurry = input.relativeSharpness.enumerated().filter { $0.element < 50 }.map { $0.offset + 1 }
        return Verdict(sameScene: true, best: best + 1, blurry: blurry, reason: "Highest measured sharpness.")
    }
}

/// Shared HTTP plumbing.
enum JudgeHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // The local model can be slow, especially when it first wakes up.
        configuration.timeoutIntervalForRequest = 900
        configuration.timeoutIntervalForResource = 1800
        return URLSession(configuration: configuration)
    }()

    static func postJSON(_ url: URL, body: [String: Any], headers: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    static func get(_ url: URL, headers: [String: String] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status) else {
            let error = object?["error"]
            let message = (error as? [String: Any])?["message"] as? String
                ?? error as? String
                ?? String(data: data, encoding: .utf8)?.prefix(200).description
                ?? "no details"
            throw JudgeError.http(status, message)
        }
        guard let object else { throw JudgeError.badResponse("not JSON") }
        return object
    }
}
