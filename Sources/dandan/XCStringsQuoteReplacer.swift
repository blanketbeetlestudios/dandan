import Foundation

struct XCStringsQuoteReplacer {
    struct ReplacementStats {
        var totalReplacements: Int = 0
        var languagesAffected: Set<String> = []
        var changedKeys: [(key: String, language: String, before: String, after: String)] = []
    }

    struct XCStringsFile: Codable {
        var sourceLanguage: String
        var strings: [String: StringEntry]
        var version: String
    }

    struct StringEntry: Codable {
        var comment: String?
        var localizations: [String: LocalizationEntry]?
    }

    struct LocalizationEntry: Codable {
        var stringUnit: StringUnit?
    }

    struct StringUnit: Codable {
        var state: String
        var value: String
    }

    private let dumbQuote = "'"  // U+0027 - straight apostrophe
    private let smartQuote = "\u{2019}"  // U+2019 - right single quotation mark

    func process(fileURL: URL, previewMode: Bool) throws -> ReplacementStats {
        let data = try Data(contentsOf: fileURL)

        let decoder = JSONDecoder()
        var xcstrings = try decoder.decode(XCStringsFile.self, from: data)

        var stats = ReplacementStats()

        for (key, var entry) in xcstrings.strings {
            guard var localizations = entry.localizations else { continue }

            for (language, var localization) in localizations {
                guard var stringUnit = localization.stringUnit else { continue }

                let originalValue = stringUnit.value
                let newValue = originalValue.replacingOccurrences(of: dumbQuote, with: smartQuote)

                if originalValue != newValue {
                    let countInString = originalValue.components(separatedBy: dumbQuote).count - 1
                    stats.totalReplacements += countInString
                    stats.languagesAffected.insert(language)
                    stats.changedKeys.append((key: key, language: language, before: originalValue, after: newValue))

                    let redColorStart = "\u{001B}[31m"
                    let greenColorStart = "\u{001B}[32m"
                    let colorReset = "\u{001B}[0m"

                    print("[\(language)] \(key):")
                    print("\(redColorStart)- \"\(originalValue)\"\(colorReset)")
                    print("\(greenColorStart)+ \"\(newValue)\"\(colorReset)")
                    print()

                    if !previewMode {
                        stringUnit.value = newValue
                        localization.stringUnit = stringUnit
                        localizations[language] = localization
                    }
                }
            }

            if !previewMode {
                entry.localizations = localizations
                xcstrings.strings[key] = entry
            }
        }

        if !previewMode && stats.totalReplacements > 0 {
            try writeXCStrings(xcstrings, to: fileURL)
        }

        return stats
    }

    private func writeXCStrings(_ xcstrings: XCStringsFile, to fileURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .useDefaultKeys

        let data = try encoder.encode(xcstrings)

        var jsonString = String(data: data, encoding: .utf8)!
        jsonString = jsonString.replacingOccurrences(of: "  ", with: "  ")

        try jsonString.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}
