import Foundation

struct TranslationItem: Codable {
    let key: String
    let en: String
    let context: String
    let lang: String
    let pluralForm: String?
    let device: String?
}

struct TranslationResult: Codable {
    let key: String
    let lang: String
    let translation: String
}

struct TranslationResponse: Codable {
    let translations: [TranslationResult]
}

struct TranslationUnit {
    let id: String
    let source: String
    let note: String
    let noteSource: String?
    let fileOriginal: String?
    let element: XMLElement
    let pluralForm: String?
    let device: String?
}

struct OpenAIRequest: Codable {
    let model: String
    let input: [OpenAIMessage]
    let text: OpenAITextOptions
    let maxOutputTokens: Int
    let reasoning: OpenAIReasoningOptions?

    enum CodingKeys: String, CodingKey {
        case model
        case input
        case text
        case maxOutputTokens = "max_output_tokens"
        case reasoning
    }
}

struct OpenAIMessage: Codable {
    let role: String
    let content: String
}

struct OpenAITextOptions: Codable {
    let format: OpenAITextFormat

    enum CodingKeys: String, CodingKey {
        case format
    }
}

struct OpenAIReasoningOptions: Codable {
    let effort: String
}

enum OpenAITextFormat: Codable {
    case jsonSchema(OpenAIJSONSchema)

    enum CodingKeys: String, CodingKey {
        case type
        case name
        case description
        case schema
        case strict
    }

    enum FormatType: String, Codable {
        case jsonSchema = "json_schema"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .jsonSchema(let schema):
            try container.encode(FormatType.jsonSchema.rawValue, forKey: .type)
            try container.encode(schema.name, forKey: .name)
            if let description = schema.description {
                try container.encode(description, forKey: .description)
            }
            try container.encode(schema.schema, forKey: .schema)
            try container.encode(schema.strict, forKey: .strict)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case FormatType.jsonSchema.rawValue:
            let name = try container.decode(String.self, forKey: .name)
            let description = try container.decodeIfPresent(String.self, forKey: .description)
            let schemaObject = try container.decode(OpenAISchemaObject.self, forKey: .schema)
            let strict = try container.decode(Bool.self, forKey: .strict)
            let jsonSchema = OpenAIJSONSchema(name: name, description: description, schema: schemaObject, strict: strict)
            self = .jsonSchema(jsonSchema)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unsupported response format type: \(type)")
        }
    }
}

struct OpenAIJSONSchema: Codable {
    let name: String
    let description: String?
    let schema: OpenAISchemaObject
    let strict: Bool

    static let translationSchema: OpenAIJSONSchema = {
        let translationObject = OpenAISchemaObject(
            type: "object",
            properties: [
                "key": .init(type: "string", description: "Identifier of the string to translate", items: nil, required: nil, additionalProperties: nil),
                "lang": .init(type: "string", description: "Target language code (BCP-47, e.g., de, fr-CA, zh-Hans)", items: nil, required: nil, additionalProperties: nil),
                "translation": .init(type: "string", description: "Final localized string", items: nil, required: nil, additionalProperties: nil)
            ],
            required: ["key", "lang", "translation"],
            items: nil,
            additionalProperties: false
        )

        let schemaObject = OpenAISchemaObject(
            type: "object",
            properties: [
                "translations": .init(
                    type: "array",
                    description: "Collection of translated entries",
                    items: translationObject,
                    required: nil,
                    additionalProperties: nil
                )
            ],
            required: ["translations"],
            items: nil,
            additionalProperties: false
        )

        return OpenAIJSONSchema(
            name: "translation_response",
            description: "Translations for batched localization entries.",
            schema: schemaObject,
            strict: true
        )
    }()
}

final class OpenAISchemaObject: Codable {
    let type: String
    let properties: [String: OpenAISchemaProperty]?
    let required: [String]?
    let items: OpenAISchemaObject?
    let additionalProperties: Bool?

    init(
        type: String,
        properties: [String: OpenAISchemaProperty]? = nil,
        required: [String]? = nil,
        items: OpenAISchemaObject? = nil,
        additionalProperties: Bool? = nil
    ) {
        self.type = type
        self.properties = properties
        self.required = required
        self.items = items
        self.additionalProperties = additionalProperties
    }
}

struct OpenAISchemaProperty: Codable {
    let type: String
    let description: String?
    let items: OpenAISchemaObject?
    let required: [String]?
    let additionalProperties: Bool?

    init(
        type: String,
        description: String? = nil,
        items: OpenAISchemaObject? = nil,
        required: [String]? = nil,
        additionalProperties: Bool? = nil
    ) {
        self.type = type
        self.description = description
        self.items = items
        self.required = required
        self.additionalProperties = additionalProperties
    }
}

struct OpenAIResponse: Codable {
    let output: [OpenAIResponseOutput]?
    let outputText: String?
    let usage: OpenAIUsage?
    let error: OpenAIAPIErrorDetail?
    let refusal: String?

    enum CodingKeys: String, CodingKey {
        case output
        case outputText = "output_text"
        case usage
        case error
        case refusal
    }

    var primaryText: String? {
        let texts = output?.flatMap { $0.textSegments } ?? []
        let combined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return combined.isEmpty ? nil : combined
    }
}

struct OpenAIResponseOutput: Codable {
    let type: String
    let role: String?
    let content: [OpenAIResponseContent]?

    var textSegments: [String] {
        content?.compactMap { block in
            if block.type == "output_text" || block.type == "text" || block.type == "summary_text" {
                return block.text
            }
            return nil
        } ?? []
    }

    var refusalText: String? {
        if let refusal = content?.first(where: { $0.type == "refusal" }) {
            return refusal.refusal ?? refusal.text
        }
        return nil
    }
}

struct OpenAIResponseContent: Codable {
    let type: String
    let text: String?
    let refusal: String?
}

struct OpenAIUsage: Codable {
    let inputTokens: Int
    let outputTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
    }
}

struct OpenAIAPIErrorDetail: Codable {
    let message: String
}

struct OpenAIErrorEnvelope: Codable {
    let error: OpenAIAPIErrorDetail
}
