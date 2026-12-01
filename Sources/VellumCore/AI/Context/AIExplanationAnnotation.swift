import Foundation
import PDFKit

enum AIExplanationAnnotation {
    private static let prefix = "Vellum AI Explanation v1\n\n"
    private static let recognizedPrefixes = [prefix, "VimPDF AI Explanation v1\n\n"]
    private static let answerKey = PDFAnnotationKey(rawValue: "VellumAIAnswer")

    static func answer(in annotation: PDFAnnotation) -> String? {
        // Older saves updated only the private answer, leaving stale text in /Contents.
        (annotation.value(forAnnotationKey: answerKey) as? String) ?? decode(annotation.contents)
    }

    static func save(_ answer: String, in annotation: PDFAnnotation) {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only claim unused /Contents or the exact envelope written by Vellum.
        let contents = annotation.contents
        if contents == nil || contents.flatMap(encodedPrefix) != nil {
            annotation.contents = prefix + text
        }
        annotation.setValue(text, forAnnotationKey: answerKey)
    }

    static func encode(_ explanation: String) -> String {
        prefix + explanation.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decode(_ contents: String?) -> String? {
        guard let contents, let prefix = encodedPrefix(in: contents) else { return nil }
        let text = contents.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func encodedPrefix(in contents: String) -> String? {
        recognizedPrefixes.first { contents.hasPrefix($0) }
    }
}

enum HighlightAnnotationMetadata {
    private static let groupKey = PDFAnnotationKey(rawValue: "VellumHighlightGroup")
    private static let legacyGroupKey = PDFAnnotationKey(rawValue: "VimPDFHighlightGroup")

    static func groupID(for annotation: PDFAnnotation) -> String? {
        annotation.value(forAnnotationKey: groupKey) as? String
            ?? annotation.value(forAnnotationKey: legacyGroupKey) as? String
    }

    static func setGroupID(_ groupID: String, for annotation: PDFAnnotation) {
        annotation.setValue(groupID, forAnnotationKey: groupKey)
    }
}
