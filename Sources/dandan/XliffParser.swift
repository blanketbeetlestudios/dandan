import Foundation

class XliffParser {
    let document: XMLDocument
    let language: String
    let fileURL: URL

    init(fileURL: URL) throws {
        self.document = try XMLDocument(contentsOf: fileURL, options: [])
        self.fileURL = fileURL

        let filename = fileURL.deletingPathExtension().lastPathComponent
        self.language = filename
    }

    func findTranslationUnits(force: Bool = false) throws -> [TranslationUnit] {
        guard let root = document.rootElement() else {
            throw XliffError.invalidXML
        }

        let transUnitElements = try root.nodes(forXPath: "//trans-unit") as? [XMLElement] ?? []
        var units: [TranslationUnit] = []

        for element in transUnitElements {
            guard let id = element.attribute(forName: "id")?.stringValue else { continue }

            if element.attribute(forName: "translate")?.stringValue == "no" {
                continue
            }

            if !force {
                let targetElements = element.elements(forName: "target")
                let needsTranslation: Bool

                if targetElements.isEmpty {
                    needsTranslation = true
                } else if let target = targetElements.first {
                    let state = target.attribute(forName: "state")?.stringValue
                    let trimmedTarget = target.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                    if state == "needs-review-l10n" || trimmedTarget.isEmpty {
                        needsTranslation = true
                    } else {
                        needsTranslation = false
                    }
                } else {
                    needsTranslation = false
                }

                guard needsTranslation else { continue }
            }

            guard let sourceElement = element.elements(forName: "source").first,
                  let source = sourceElement.stringValue else { continue }

            let noteElement = element.elements(forName: "note").first
            let note = noteElement?.stringValue ?? ""
            let noteSource = noteElement?.attribute(forName: "from")?.stringValue
            let fileOriginal = findFileOriginal(for: element)

            let (pluralForm, device) = parseMetadata(from: id)

            units.append(TranslationUnit(
                id: id,
                source: source,
                note: note,
                noteSource: noteSource,
                fileOriginal: fileOriginal,
                element: element,
                pluralForm: pluralForm,
                device: device
            ))
        }

        return units
    }

    private func parseMetadata(from id: String) -> (pluralForm: String?, device: String?) {
        let components = id.components(separatedBy: "|==|")
        guard components.count > 1 else {
            return (nil, nil)
        }

        let metadata = components[1]

        var pluralForm: String?
        var device: String?

        let parts = metadata.components(separatedBy: ".")
        for (index, part) in parts.enumerated() {
            if part == "plural" && index + 1 < parts.count {
                pluralForm = parts[index + 1]
            } else if part == "device" && index + 1 < parts.count {
                device = parts[index + 1]
            }
        }

        return (pluralForm, device)
    }

    func applyTranslation(key: String, origin: String?, translation: String) throws {
        guard let root = document.rootElement() else {
            throw XliffError.invalidXML
        }

        let escapedKey = key.replacingOccurrences(of: "'", with: "&apos;")
        var transUnitNodes: [XMLElement] = []

        if let origin = origin, !origin.isEmpty {
            let escapedOrigin = origin.replacingOccurrences(of: "'", with: "&apos;")
            let originXPath = "//file[@original='\(escapedOrigin)']//trans-unit[@id='\(escapedKey)']"
            if let originNodes = try root.nodes(forXPath: originXPath) as? [XMLElement], !originNodes.isEmpty {
                transUnitNodes = originNodes
            }
        }

        if transUnitNodes.isEmpty {
            let fallbackXPath = "//trans-unit[@id='\(escapedKey)']"
            transUnitNodes = try root.nodes(forXPath: fallbackXPath) as? [XMLElement] ?? []
        }

        guard let transUnit = transUnitNodes.first else {
            if let origin = origin, !origin.isEmpty {
                throw XliffError.transUnitNotFound("\(key) (origin: \(origin))")
            } else {
                throw XliffError.transUnitNotFound(key)
            }
        }

        let existingTargets = transUnit.elements(forName: "target")
        if let existingTarget = existingTargets.first {
            existingTarget.setStringValue(translation, resolvingEntities: false)
            if let stateAttr = existingTarget.attribute(forName: "state") {
                stateAttr.stringValue = "translated"
            } else {
                existingTarget.addAttribute(XMLNode.attribute(withName: "state", stringValue: "translated") as! XMLNode)
            }
        } else {
            let targetElement = XMLElement(name: "target")
            targetElement.setStringValue(translation, resolvingEntities: false)
            targetElement.addAttribute(XMLNode.attribute(withName: "state", stringValue: "translated") as! XMLNode)

            if let sourceElement = transUnit.elements(forName: "source").first,
               let sourceIndex = transUnit.children?.firstIndex(where: { $0 === sourceElement }) {
                transUnit.insertChild(targetElement, at: sourceIndex + 1)
            } else {
                transUnit.addChild(targetElement)
            }
        }
    }

    func write(to url: URL) throws {
        let xmlData = document.xmlData(options: [.nodePrettyPrint])
        try xmlData.write(to: url)
    }

    private func findFileOriginal(for transUnit: XMLElement) -> String? {
        var currentNode: XMLNode? = transUnit

        while let parent = currentNode?.parent {
            if let parentElement = parent as? XMLElement, parentElement.name == "file" {
                return parentElement.attribute(forName: "original")?.stringValue
            }

            currentNode = parent
        }

        return nil
    }
}

enum XliffError: Error, LocalizedError {
    case invalidXML
    case transUnitNotFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidXML:
            return "Invalid XLIFF XML structure"
        case .transUnitNotFound(let key):
            return "Translation unit not found: \(key)"
        }
    }
}
