import Foundation
import PDFKit

enum AIExplanationAnnotation {
    private static let prefix = "Vellum AI Explanation v1\n\n"
    private static let recognizedPrefixes = [prefix, "VimPDF AI Explanation v1\n\n"]
    private static let answerKey = PDFAnnotationKey(rawValue: "VellumAIAnswer")
    private static let literalNoteKey = PDFAnnotationKey(rawValue: "VellumLiteralNote")

    static func answer(in annotation: PDFAnnotation) -> String? {
        // Older saves updated only the private answer, leaving stale text in /Contents.
        if let answer = annotation.value(forAnnotationKey: answerKey) as? String { return answer }
        guard let answer = decode(annotation.contents), !hasLiteralNote(annotation) else { return nil }
        return answer
    }

    static func note(in annotation: PDFAnnotation) -> String {
        guard let contents = annotation.contents else { return "" }
        return encodedPrefix(in: contents) == nil || hasLiteralNote(annotation) ? contents : ""
    }

    static func saveNote(_ text: String, in annotation: PDFAnnotation) {
        // Migrate legacy envelope-only answers before giving /Contents to the user.
        if annotation.value(forAnnotationKey: answerKey) == nil, let explanation = answer(in: annotation) {
            annotation.setValue(explanation, forAnnotationKey: answerKey)
        }
        setLiteralNote(encodedPrefix(in: text) != nil, in: annotation)
        annotation.contents = text
    }

    static func hasLiteralNote(_ annotation: PDFAnnotation) -> Bool {
        (annotation.value(forAnnotationKey: literalNoteKey) as? NSNumber)?.boolValue == true
    }

    static func setLiteralNote(_ literal: Bool, in annotation: PDFAnnotation) {
        if literal {
            annotation.setBoolean(true, forAnnotationKey: literalNoteKey)
        } else if hasLiteralNote(annotation) {
            annotation.removeValue(forAnnotationKey: literalNoteKey)
        }
    }

    static func save(_ answer: String, in annotation: PDFAnnotation) {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only claim unused /Contents or the exact envelope written by Vellum.
        let contents = annotation.contents
        if contents == nil || (contents.flatMap(encodedPrefix) != nil && !hasLiteralNote(annotation)) {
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
