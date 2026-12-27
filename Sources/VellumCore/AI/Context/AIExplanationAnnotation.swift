import Foundation
import PDFKit

enum AIExplanationAnnotation {
    private static let prefix = "Vellum AI Explanation v1\n\n"
    private static let recognizedPrefixes = [prefix, "VimPDF AI Explanation v1\n\n"]
    private static let answerKey = PDFAnnotationKey(rawValue: "VellumAIAnswer")
    private static let literalNoteKey = PDFAnnotationKey(rawValue: "VellumLiteralNote")

    // A legacy envelope can have no private answer, or a different one. Undo
    // and native popup writes must preserve these raw fields independently.
    struct Fields: Equatable {
        private let contents: NSString?
        private let answer: NSString?
        private let literal: Bool

        init(_ annotation: PDFAnnotation) {
            contents = annotation.contents as NSString?
            answer = annotation.value(forAnnotationKey: answerKey) as? NSString
            literal = hasLiteralNote(annotation)
        }

        func apply(to annotation: PDFAnnotation) {
            if (annotation.contents as NSString?) != contents { annotation.contents = contents as String? }
            if (annotation.value(forAnnotationKey: answerKey) as? NSString) != answer {
                if let answer { annotation.setValue(answer, forAnnotationKey: answerKey) }
                else { annotation.removeValue(forAnnotationKey: answerKey) }
            }
            setLiteralNote(literal, in: annotation)
        }
    }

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
