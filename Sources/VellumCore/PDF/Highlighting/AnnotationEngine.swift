@preconcurrency import AppKit
import ObjectiveC
import PDFKit

extension Notification.Name {
    static let vellumAnnotationsDidChange = Notification.Name("VellumAnnotationsDidChange")
}

// Never identify a live annotation by /NM, its rectangle, a shared answer or
// an object address. All of them can be reused by an unrelated annotation.
@MainActor
enum AnnotationIdentity {
    private static var key: UInt8 = 0

    static func id(of annotation: PDFAnnotation) -> UUID {
        if let id = objc_getAssociatedObject(annotation, &key) as? UUID { return id }
        let id = UUID()
        objc_setAssociatedObject(annotation, &key, id, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return id
    }
}

// NSWindow's Edit commands use undo: / redo:, not UndoManager's zero-argument
// methods. Supply this target only for the focused reader, never a field editor.
@MainActor
final class AnnotationUndoManager: UndoManager, NSMenuItemValidation {
    @objc(undo:) func undoEdit(_ sender: Any?) { if canUndo { undo() } }
    @objc(redo:) func redoEdit(_ sender: Any?) { if canRedo { redo() } }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undoEdit(_:)): canUndo
        case #selector(redoEdit(_:)): canRedo
        default: false
        }
    }
}

@MainActor
final class AnnotationEngine {
    private static var key: UInt8 = 0

    static func existing(for document: PDFDocument) -> AnnotationEngine? {
        objc_getAssociatedObject(document, &key) as? AnnotationEngine
    }

    static func shared(for document: PDFDocument, reader: VellumPDFView? = nil) -> AnnotationEngine {
        let engine: AnnotationEngine
        if let attached = existing(for: document) {
            engine = attached
        } else {
            engine = AnnotationEngine(document: document)
            objc_setAssociatedObject(document, &key, engine, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        if let reader {
            engine.reader = reader
            if let state = reader.appState { engine.state = state }
        }
        return engine
    }

    static func detach(from document: PDFDocument) {
        guard let engine = existing(for: document) else { return }
        engine.undoManager.removeAllActions()
        engine.releaseIndex()
        engine.document = nil
        objc_setAssociatedObject(document, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    let undoManager = AnnotationUndoManager()
    private weak var document: PDFDocument?
    private weak var reader: VellumPDFView?
    private weak var state: AppState?
    private var index: AnnotationIndex?

    private init(document: PDFDocument) {
        self.document = document
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = 50
    }

    func releaseIndex() {
        index?.cancel()
        index = nil
    }

    func highlightIndex(in document: PDFDocument, displayBox: PDFDisplayBox) -> AnnotationIndex {
        if let index, index.displayBox == displayBox, index.pageCount == document.pageCount { return index }
        releaseIndex()
        let fresh = AnnotationIndex(document: document, displayBox: displayBox)
        index = fresh
        return fresh
    }

    // The complete selection must still belong to the attachment that issued the
    // command. A late AI callback or stale PDFSelection must not edit an old tab.
    func edit(on pages: [PDFPage], _ body: (AnnotationEdit) -> Void) {
        guard let document, !document.isLocked, !document.isEncrypted || document.allowsCommenting, !pages.isEmpty,
              pages.allSatisfy({ $0.document === document && document.index(for: $0) < document.pageCount }) else { return }
        let edit = AnnotationEdit()
        body(edit)
        guard !edit.isEmpty else { return }
        edit.seal()
        register(edit)
        publish(edit, in: document)
    }

    func replaceNote(_ text: String, in annotation: PDFAnnotation, state: AppState) {
        guard let page = annotation.page else { return }
        self.state = state
        edit(on: [page]) { edit in
            edit.update(annotation) { AIExplanationAnnotation.saveNote(text, in: annotation) }
        }
    }

    private func register(_ edit: AnnotationEdit) {
        let group = !undoManager.isUndoing && !undoManager.isRedoing
        if group { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { engine in engine.reverse(edit) }
        if group { undoManager.endUndoGrouping() }
    }

    private func reverse(_ edit: AnnotationEdit) {
        guard let document, reader?.owns(document) != false, !document.isLocked,
              !document.isEncrypted || document.allowsCommenting, edit.isApplicable(to: document) else {
            index?.invalidate(edit.pages)
            // Foundation is still building the inverse group. Resetting the
            // manager here would discard the group before it can be closed.
            undoManager.removeAllActions(withTarget: self)
            state?.showNotification(AppUILanguage.saved().text(.annotationUndoConflict), kind: .warning)
            return
        }
        let opposite = edit.reversed()
        register(opposite)
        publish(opposite, in: document)
    }

    private func publish(_ edit: AnnotationEdit, in document: PDFDocument) {
        let changed = edit.pages
        index?.invalidate(changed)
        if reader?.document === document { reader?.needsDisplay = true }
        PDFAnnotationPersistence.state(for: document)?.save(
            document, changedPages: changed, restoringPopup: edit.restoredPopup
        ) { [weak state, weak document] in
            if let document { state?.resolveAnnotationFailure(for: document) }
        }
        NotificationCenter.default.post(name: .vellumAnnotationsDidChange, object: document)
    }
}

// One transaction per user gesture. Attached marks and pages are weak. Only a
// *detached* mark (and its matching detached popup) is owned until undo, so we
// preserve native appearance streams and unknown third-party properties rather
// than approximating a foreign annotation from a list of supported fields.
@MainActor
final class AnnotationEdit {
    private struct Target {
        weak var page: PDFPage?
        weak var annotation: PDFAnnotation?
        let pageIndex: Int
        let expected: Attributes

        init(_ annotation: PDFAnnotation, on page: PDFPage) {
            self.page = page
            self.annotation = annotation
            pageIndex = page.document!.index(for: page)
            expected = Attributes(annotation)
        }
    }

    private enum Operation {
        case update(Attributes)
        case remove
        case restore(PDFAnnotation, PDFAnnotation?)
    }

    private typealias Change = (target: Target, operation: Operation)
    private var changes: [Change] = []
    fileprivate var isEmpty: Bool { changes.isEmpty }
    fileprivate private(set) var restoredPopup = false
    fileprivate var pages: IndexSet { IndexSet(membership.keys) }
    private var membership: [Int: Set<UUID>] = [:]

    func update(_ annotation: PDFAnnotation, _ apply: () -> Void) {
        let before = Attributes(annotation)
        apply()
        let after = Target(annotation, on: annotation.page!)
        guard after.expected != before else { return }
        changes.append((after, .update(before)))
    }

    func add(_ annotation: PDFAnnotation, to page: PDFPage, popup: PDFAnnotation? = nil) {
        if let popup {
            if annotation.popup !== popup { annotation.popup = popup }
            // Reattaching the parent first makes PDFKit show the popup in
            // memory but omit it from the page's serialized /Annots array.
            page.addAnnotation(popup)
            restoredPopup = true
        }
        page.addAnnotation(annotation)
        changes.append((Target(annotation, on: page), .remove))
    }

    func remove(_ annotation: PDFAnnotation, from page: PDFPage) {
        let popup = annotation.popup
        if let popup { page.removeAnnotation(popup) }
        page.removeAnnotation(annotation)
        changes.append((Target(annotation, on: page), .restore(annotation, popup)))
    }

    fileprivate func seal() {
        for (target, _) in changes where membership[target.pageIndex] == nil {
            if let page = target.page { membership[target.pageIndex] = Self.ids(on: page) }
        }
    }

    private static func ids(on page: PDFPage) -> Set<UUID> {
        Set(page.annotations.lazy.filter { $0.type == "Highlight" || $0.type == "Popup" }.map { AnnotationIdentity.id(of: $0) })
    }

    // Preflight *every* page and target before mutating any part of a group.
    // In particular, an undo of deletion may not graft a detached note onto a
    // page where somebody has since supplied a replacement.
    fileprivate func isApplicable(to document: PDFDocument) -> Bool {
        for (index, expected) in membership {
            guard index < document.pageCount, let page = document.page(at: index), Self.ids(on: page) == expected else { return false }
        }
        for change in changes {
            let target = change.target
            guard let page = target.page, page.document === document, document.index(for: page) == target.pageIndex,
                  let annotation = target.annotation, annotation.type == "Highlight",
                  Attributes(annotation) == target.expected else { return false }
            switch change.operation {
            case .restore(_, let popup):
                guard annotation.page == nil || annotation.page === page,
                      popup?.page == nil || popup?.page === page else { return false }
            case .update, .remove:
                guard annotation.page === page else { return false }
            }
        }
        return true
    }

    fileprivate func reversed() -> AnnotationEdit {
        let inverse = AnnotationEdit()
        for change in changes {
            let target = change.target
            switch change.operation {
            case .update(let before):
                let annotation = target.annotation!
                inverse.update(annotation) { before.apply(to: annotation) }
            case .remove:
                inverse.remove(target.annotation!, from: target.page!)
            case .restore(let annotation, let popup):
                inverse.add(annotation, to: target.page!, popup: popup)
            }
        }
        inverse.seal()
        return inverse
    }

    private struct Attributes: Equatable {
        let color: NSColor
        let fields: AIExplanationAnnotation.Fields
        let bounds: CGRect
        let quads: [NSValue]?
        let group: String?
        let name: String?
        let author: String?
        let display: Bool
        let print: Bool
        let popup: ObjectIdentifier?

        init(_ annotation: PDFAnnotation) {
            color = annotation.color
            fields = AIExplanationAnnotation.Fields(annotation)
            bounds = annotation.bounds
            quads = annotation.quadrilateralPoints
            group = HighlightAnnotationMetadata.groupID(for: annotation)
            name = annotation.value(forAnnotationKey: .name) as? String
            author = annotation.userName
            display = annotation.shouldDisplay
            print = annotation.shouldPrint
            popup = annotation.popup.map(ObjectIdentifier.init)
        }

        func apply(to annotation: PDFAnnotation) {
            if color != annotation.color { annotation.color = color }
            fields.apply(to: annotation)
        }
    }
}
