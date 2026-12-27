@preconcurrency import AppKit
import PDFKit

// PDFKit stays on the main actor. Only the current, interruptible page scan
// holds native annotations; completed pages contain value fragments. A tagged
// group can span pages, so replacing one fragment dirties the whole row but
// never requires selecting text on its other pages again.
@MainActor
final class AnnotationIndex {
    private weak var document: PDFDocument?
    let displayBox: PDFDisplayBox
    let pageCount: Int
    private var pending: IndexSet
    private var scan: PageScan?
    private var pageGroups: [Int: [UUID]] = [:]
    private var taggedIDs: [String: UUID] = [:]
    private var fragments: [UUID: [Int: Fragment]] = [:]
    private var dirty: Set<UUID> = []
    private var rows: [UUID: HighlightListItem] = [:]
    private var answers: [Int: [Answer]] = [:]
    private var savedHistory: [AIExplanationHistoryItem]?
    private var ordered: [HighlightListItem] = []
    private var needsOrdering = false
    private var position: [UUID: Int] = [:]
    private weak var lastPage: PDFPage?

    init(document: PDFDocument, displayBox: PDFDisplayBox) {
        self.document = document
        self.displayBox = displayBox
        pageCount = document.pageCount
        pending = IndexSet(integersIn: 0..<pageCount)
    }

    func cancel() {
        document = nil
        scan = nil
    }

    func invalidate(_ pages: IndexSet) {
        if let scan, pages.contains(scan.index) { self.scan = nil }
        pending.formUnion(pages)
        savedHistory = nil
    }

    // Synchronous callers may also be inspecting a page just edited through
    // PDFKit itself. Reconcile visible membership without walking the document.
    func reconcile(_ page: PDFPage?) {
        guard let document, let page = page ?? lastPage, page.document === document else { return }
        let index = document.index(for: page)
        guard index < pageCount, !pending.contains(index) else { return }
        let current = page.annotations.lazy.filter { $0.type == "Highlight" && $0.shouldDisplay }
        var count = 0
        for annotation in current {
            guard position[AnnotationIdentity.id(of: annotation)] != nil else { invalidate([index]); return }
            count += 1
        }
        let previous = pageGroups[index]?.reduce(0) { $0 + (fragments[$1]?[index]?.location.members.count ?? 0) } ?? 0
        if count != previous { invalidate([index]) }
    }

    func items() -> [HighlightListItem] {
        guard document != nil else { return [] }
        while !pending.isEmpty || !dirty.isEmpty { step() }
        orderRows()
        return ordered
    }

    // A warm gn/gN or a tiny document can navigate in this key event. A cold
    // scan yields between small slices, including within dense annotated pages.
    func advance() -> Bool {
        guard document != nil else { return false }
        let deadline = ContinuousClock.now + .milliseconds(3)
        var remaining = 12
        while !pending.isEmpty || !dirty.isEmpty, remaining > 0, ContinuousClock.now < deadline {
            step()
            remaining -= 1
        }
        guard pending.isEmpty, dirty.isEmpty else { return false }
        orderRows()
        return true
    }

    func load(while current: @MainActor () -> Bool) async -> [HighlightListItem] {
        while !Task.isCancelled, document != nil, current() {
            if advance() { return ordered }
            await Task.yield()
        }
        // Abandon only the in-progress page. Completed fragments remain useful
        // for the next request; cancellation must not pin a native page.
        scan = nil
        return []
    }

    func row(for annotation: PDFAnnotation) -> Int? {
        position[AnnotationIdentity.id(of: annotation)]
    }

    func history() -> [AIExplanationHistoryItem] {
        guard let document, pending.isEmpty, dirty.isEmpty else { return [] }
        if let savedHistory { return savedHistory }
        let url = document.documentURL
        let name = url?.lastPathComponent ?? AppUILanguage.saved().text(.untitled)
        let key = url?.standardizedFileURL.path
        var seen = Set<Answer.Key>()
        var history: [AIExplanationHistoryItem] = []
        for page in answers.keys.sorted() {
            for answer in answers[page]! where seen.insert(answer.key).inserted {
                history.append(AIExplanationHistoryItem(
                    id: answer.id, selectedText: answer.text.nilIfEmpty ?? answer.explanation.aiPopoverTitle,
                    explanation: answer.explanation, fileName: name, documentKey: key,
                    pageNumbers: [page + 1], updatedAt: answer.updatedAt
                ))
            }
        }
        history.sort { $0.updatedAt > $1.updatedAt }
        savedHistory = history
        return history
    }

    private func step() {
        guard let document else { return }
        guard let index = pending.first else {
            updateRows()
            return
        }
        autoreleasepool {
            if scan == nil {
                guard index < document.pageCount, let page = document.page(at: index) else {
                    replace(page: index, with: [], answers: [])
                    return
                }
                lastPage = page
                scan = PageScan(index: index, page: page, displayBox: displayBox)
            }
            guard let scan, scan.advance() else { return }
            replace(page: scan.index, with: scan.groups, answers: scan.answers)
            self.scan = nil
        }
    }

    private func replace(page: Int, with groups: [Fragment], answers: [Answer]) {
        pending.remove(page)
        self.answers[page] = answers.isEmpty ? nil : answers
        if let old = pageGroups.removeValue(forKey: page) {
            for id in old {
                fragments[id]?[page] = nil
                dirty.insert(id)
            }
        }
        for fragment in groups {
            let first = fragment.location.members[0].id
            let id: UUID
            if let group = fragment.group {
                id = taggedIDs[group] ?? first
                taggedIDs[group] = id
            } else {
                id = first
            }
            pageGroups[page, default: []].append(id)
            fragments[id, default: [:]][page] = fragment
            dirty.insert(id)
        }
    }

    private func updateRows() {
        needsOrdering = true
        for _ in 0..<32 {
            guard let id = dirty.popFirst() else { break }
            guard let parts = fragments[id], !parts.isEmpty else {
                fragments[id] = nil
                rows[id] = nil
                continue
            }
            rows[id] = Fragment.item(id: id, parts: parts.values.sorted { $0.location.pageIndex < $1.location.pageIndex })
        }
    }

    private func orderRows() {
        guard needsOrdering else { return }
        needsOrdering = false
        ordered.removeAll(keepingCapacity: true)
        position.removeAll(keepingCapacity: true)
        for page in pageGroups.keys.sorted() {
            for id in pageGroups[page]! {
                guard let item = rows[id], item.locations.first?.pageIndex == page else { continue }
                for location in item.locations {
                    for member in location.members { position[member.id] = ordered.count }
                }
                ordered.append(item)
            }
        }
    }
}

private struct Answer {
    enum Key: Hashable {
        case group(String)
        case legacy(Int, CGRect, String)
    }

    let key: Key
    let id: UUID
    let text: String
    let explanation: String
    let updatedAt: Date
}

private struct Fragment {
    let group: String?
    let location: HighlightListItem.Location
    let bounds: CGRect
    let text: String
    let notes: [String]
    let explanations: [String]
    let colors: Set<HighlightColor>

    static func item(id: UUID, parts: [Fragment]) -> HighlightListItem {
        let numbers = parts.map { $0.location.pageIndex + 1 }
        let text = parts.lazy.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        let note = unique(parts.flatMap(\.notes))
        let explanation = unique(parts.flatMap(\.explanations))
        let search = ([text, note, explanation] + numbers.map(String.init)).filter { !$0.isEmpty }.joined(separator: " ")
        return HighlightListItem(
            id: id, text: text, pageNumbers: numbers, note: note, explanation: explanation,
            colors: parts.reduce(into: []) { $0.formUnion($1.colors) }, bounds: parts[0].bounds,
            searchableText: search, locations: parts.map(\.location)
        )
    }

    private static func unique(_ strings: [String]) -> String {
        var seen = Set<String>()
        return strings.filter { seen.insert($0).inserted }.joined(separator: "\n\n")
    }
}

@MainActor
private final class PageScan {
    private struct Mark {
        let member: HighlightListItem.Member
        let group: String?
        let color: NSColor
        let regions: [CGRect]
        let display: CGRect
        let text: String
        let note: String
        let explanation: String?
    }

    let index: Int
    private let page: PDFPage
    private let geometry: PDFPageDisplayGeometry
    private let annotations: [PDFAnnotation]
    private var cursor = 0
    private var marks: [Mark] = []
    private(set) var answers: [Answer] = []
    private(set) var groups: [Fragment] = []
    private var tagged: [String: [Int]] = [:]
    private var explained: [String: [Int]] = [:]
    private var legacy: [Int] = []
    private var seen = Set<Int>()
    private var next = 0
    private var component: [Int] = []
    private var source = 0
    private var candidate = 0
    private static let swatches = HighlightColor.allCases.map { ($0, $0.annotationColor) }

    init(index: Int, page: PDFPage, displayBox: PDFDisplayBox) {
        self.index = index
        self.page = page
        geometry = PDFPageDisplayGeometry(page: page, box: displayBox)
        annotations = page.annotations
    }

    func advance() -> Bool {
        let end = min(annotations.count, cursor + 8)
        while cursor < end {
            let annotation = annotations[cursor]
            cursor += 1
            guard annotation.type == "Highlight" else { continue }
            let explanation = AIExplanationAnnotation.answer(in: annotation)
            guard annotation.shouldDisplay || explanation != nil else { continue }
            let id = AnnotationIdentity.id(of: annotation)
            let group = HighlightAnnotationMetadata.groupID(for: annotation)?.nilIfEmpty
            let regions = HighlightGeometry.regions(for: annotation)
            let text = regions.compactMap {
                page.selection(for: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            }.joined(separator: "\n")
            if let explanation {
                let key = group.map(Answer.Key.group) ?? .legacy(index, annotation.bounds.integral, explanation)
                answers.append(Answer(key: key, id: id, text: text, explanation: explanation,
                                      updatedAt: annotation.modificationDate ?? .distantPast))
            }
            guard annotation.shouldDisplay else { continue }
            marks.append(Mark(
                member: .init(id: id, bounds: annotation.bounds), group: group,
                color: annotation.color, regions: regions,
                display: geometry.rect(forPageRect: regions.first ?? annotation.bounds),
                text: text, note: AIExplanationAnnotation.note(in: annotation), explanation: explanation
            ))
        }
        guard cursor == annotations.count else { return false }
        guard !marks.isEmpty else { return true }
        if next == 0, component.isEmpty {
            // Swift's stable sort retains native order for coincident rectangles.
            marks.sort {
                $0.display.maxY == $1.display.maxY ? $0.display.minX < $1.display.minX : $0.display.maxY > $1.display.maxY
            }
            for (i, mark) in marks.enumerated() {
                if let group = mark.group { tagged[group, default: []].append(i) }
                else if let answer = mark.explanation { explained[answer, default: []].append(i) }
                else { legacy.append(i) }
            }
        }

        var comparisons = 512
        let limit = min(next + 32, marks.count)
        while next < limit {
            if component.isEmpty, seen.contains(next) { next += 1; continue }
            let mark = marks[next]
            let indices: [Int]
            if let group = mark.group { indices = tagged[group]! }
            else if let answer = mark.explanation { indices = explained[answer]! }
            else {
                guard extendComponent(comparisons: &comparisons) else { return false }
                indices = component.sorted()
                component.removeAll(keepingCapacity: true)
            }
            next += 1
            seen.formUnion(indices)
            let members = indices.map { marks[$0] }
            let colors = Set(members.compactMap { mark in
                Self.swatches.first { HighlightGeometry.colorsMatch(mark.color, $0.1) }?.0
            })
            groups.append(Fragment(
                group: mark.group, location: .init(pageIndex: index, members: members.map(\.member)),
                bounds: members.reduce(CGRect.null) { $0.union($1.member.bounds) },
                text: members.compactMap { $0.text.nilIfEmpty }.joined(separator: "\n"),
                notes: members.compactMap { $0.note.nilIfEmpty }, explanations: members.compactMap(\.explanation), colors: colors
            ))
        }
        return next == marks.count
    }

    // Legacy, untagged highlights use connected components. Bound comparisons
    // as well as page reads: a single dense page can contain thousands of marks.
    private func extendComponent(comparisons: inout Int) -> Bool {
        if component.isEmpty {
            component.append(next)
            seen.insert(next)
            source = 0
        }
        while source < component.count {
            let lhs = marks[component[source]]
            while candidate < legacy.count {
                guard comparisons > 0 else { return false }
                comparisons -= 1
                let j = legacy[candidate]
                candidate += 1
                guard !seen.contains(j) else { continue }
                let rhs = marks[j]
                guard lhs.regions.contains(where: { a in rhs.regions.contains { HighlightGeometry.rectsAreConnected(a, $0) } }),
                      HighlightGeometry.colorsMatch(marks[next].color, rhs.color) else { continue }
                seen.insert(j)
                component.append(j)
            }
            source += 1
            candidate = 0
        }
        return true
    }
}
