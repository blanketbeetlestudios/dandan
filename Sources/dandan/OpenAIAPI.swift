import Foundation

class OpenAIAPI {
    let apiKey: String
    let systemPrompt: String
    let preservedTerms: [String]
    let reasoningEffort: String
    private let session: URLSession

    private let endpoint = URL(string: "https://api.openai.com/v1/responses")!
    private let model = "gpt-5.2"
    private let maxOutputTokens = 4096
    var totalInputTokens = 0
    var totalOutputTokens = 0

    init(apiKey: String, systemPrompt: String, preservedTerms: [String], reasoningEffort: String) {
        self.apiKey = apiKey
        self.preservedTerms = preservedTerms
        self.systemPrompt = OpenAIAPI.buildSystemPrompt(base: systemPrompt, preservedTerms: preservedTerms)
        self.reasoningEffort = reasoningEffort
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 200
        configuration.timeoutIntervalForResource = 200
        self.session = URLSession(configuration: configuration)
    }

    private static func buildSystemPrompt(base: String, preservedTerms: [String]) -> String {
        guard !preservedTerms.isEmpty else { return base }

        let formattedTerms = preservedTerms.map { "- \($0)" }.joined(separator: "\n")
        let instruction = """

## Preserved Terms

Please leave the following substrings exactly as written. If strings seem to be minor variations of these (no spaces, capitalization differences, minor suffixes/prefixes added, etc.) do not modify those either. Do not translate, re-order, or change their punctuation:
\(formattedTerms)
"""

        return base + instruction
    }

    func translateBatch(_ items: [TranslationItem], isRetry: Bool = false) async throws -> [TranslationResult] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let itemsJSON = try encoder.encode(items)

        guard let itemsString = String(data: itemsJSON, encoding: .utf8) else {
            throw OpenAIAPIError.encodingFailed
        }

        var userPrompt = itemsString
        if isRetry {
            userPrompt += "\n\nThe prior attempt failed to satisfy the required JSON schema. Please return a response that exactly matches it."
        }

        let request = OpenAIRequest(
            model: model,
            input: [
                OpenAIMessage(role: "developer", content: systemPrompt),
                OpenAIMessage(role: "user", content: userPrompt)
            ],
            text: OpenAITextOptions(format: .jsonSchema(OpenAIJSONSchema.translationSchema)),
            maxOutputTokens: maxOutputTokens,
            reasoning: OpenAIReasoningOptions(effort: reasoningEffort)
        )

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let requestEncoder = JSONEncoder()
        requestEncoder.outputFormatting = [.sortedKeys]
        urlRequest.httpBody = try requestEncoder.encode(request)

        let (data, response) = try await session.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenAIAPIError.invalidResponse
        }

        guard httpResponse.statusCode == 200 else {
            if let apiError = try? JSONDecoder().decode(OpenAIErrorEnvelope.self, from: data) {
                throw OpenAIAPIError.httpError(statusCode: httpResponse.statusCode, body: apiError.error.message)
            } else {
                let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
                throw OpenAIAPIError.httpError(statusCode: httpResponse.statusCode, body: errorBody)
            }
        }

        let decoder = JSONDecoder()
        let openAIResponse = try decoder.decode(OpenAIResponse.self, from: data)

        if let refusal = openAIResponse.refusal, !refusal.isEmpty {
            throw OpenAIAPIError.refusal(reason: refusal)
        }

        if let contentRefusal = openAIResponse.output?.compactMap({ $0.refusalText }).first, !contentRefusal.isEmpty {
            throw OpenAIAPIError.refusal(reason: contentRefusal)
        }

        if let responseError = openAIResponse.error {
            throw OpenAIAPIError.httpError(statusCode: 200, body: responseError.message)
        }

        if let usage = openAIResponse.usage {
            totalInputTokens += usage.inputTokens
            totalOutputTokens += usage.outputTokens
        }

        guard let jsonText = openAIResponse.outputText ?? openAIResponse.primaryText else {
            throw OpenAIAPIError.noContent
        }

        let trimmedJSONText = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let jsonData = trimmedJSONText.data(using: .utf8) else {
            let encodingError = NSError(
                domain: "OpenAIAPI",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Could not convert string to UTF-8 data"]
            )
            throw OpenAIAPIError.invalidJSON(rawResponse: trimmedJSONText, underlyingError: encodingError)
        }

        do {
            let translationResponse = try decoder.decode(TranslationResponse.self, from: jsonData)
            return translationResponse.translations
        } catch {
            print("\n❌ JSON Decoding failed. Raw OpenAI response:")
            print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
            print(trimmedJSONText)
            print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n")
            throw OpenAIAPIError.invalidJSON(rawResponse: trimmedJSONText, underlyingError: error)
        }
    }

    func calculateCost() -> Double {
        let inputCostPerMillion = 1.25
        let outputCostPerMillion = 10.0

        let inputCost = (Double(totalInputTokens) / 1_000_000.0) * inputCostPerMillion
        let outputCost = (Double(totalOutputTokens) / 1_000_000.0) * outputCostPerMillion

        return inputCost + outputCost
    }
}

enum OpenAIAPIError: Error, LocalizedError {
    case encodingFailed
    case invalidResponse
    case httpError(statusCode: Int, body: String)
    case refusal(reason: String)
    case noContent
    case invalidJSON(rawResponse: String, underlyingError: Error)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode request"
        case .invalidResponse:
            return "Invalid response from API"
        case .httpError(let statusCode, let body):
            return "HTTP error \(statusCode): \(body)"
        case .refusal(let reason):
            return "The model refused to comply: \(reason)"
        case .noContent:
            return "No content in API response"
        case .invalidJSON(let rawResponse, let underlyingError):
            return "Failed to parse JSON response. Underlying error: \(underlyingError.localizedDescription)\nRaw response:\n\(rawResponse)"
        }
    }
}
