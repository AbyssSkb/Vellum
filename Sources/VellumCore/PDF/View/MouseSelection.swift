@preconcurrency import AppKit
import PDFKit

struct MouseTextSelectionEndpoint {
    let pageIndex: Int
    let lowerOffset: Int
    let upperOffset: Int

    static func selectionRange(
        anchor: MouseTextSelectionEndpoint,
        extent: MouseTextSelectionEndpoint
    ) -> (startPageIndex: Int, start: Int, endPageIndex: Int, end: Int)? {
        let anchorStart = (anchor.pageIndex, anchor.lowerOffset)
        let extentStart = (extent.pageIndex, extent.lowerOffset)
        let anchorEnd = (anchor.pageIndex, anchor.upperOffset)
        let extentEnd = (extent.pageIndex, extent.upperOffset)
        let start = anchorStart < extentStart ? anchorStart : extentStart
        let end = anchorEnd > extentEnd ? anchorEnd : extentEnd
        guard end > start else { return nil }
        return (start.0, start.1, end.0, end.1)
    }
}

@MainActor
final class MouseSelection {
    var doubleClickPoint: NSPoint?
    var horizontalOrigin: CGFloat?
    var handledDoubleClick = false
    var didDrag = false
    var completedInitialInteraction = false

    func resetGesture() {
        didDrag = false
        horizontalOrigin = nil
        doubleClickPoint = nil
        handledDoubleClick = false
        completedInitialInteraction = false
    }

    func endpoint(
        in view: VellumPDFView,
        on page: PDFPage,
        pageIndex: Int,
        pointOnPage: NSPoint,
        requiresCharacterHit: Bool
    ) -> MouseTextSelectionEndpoint? {
        let characterCount = page.numberOfCharacters
        guard characterCount > 0 else { return nil }

        let lines = view.selectionController.cache.layout(on: page, box: view.displayBox).readingLines
        if let characterEndpoint = mouseTextSelectionCharacterEndpoint(
            pointOnPage: pointOnPage,
            requiresCharacterHit: requiresCharacterHit,
            lines: lines,
            characterCount: characterCount
        ) {
            return characterEndpoint
        }

        if let line = mouseTextSelectionLine(at: pointOnPage, in: lines) {
            if requiresCharacterHit {
                guard mouseTextSelectionLine(line, contains: pointOnPage) else { return nil }
            }

            if let caret = view.targetCaret(in: line, preferredX: pointOnPage.x) {
                let offset = min(max(caret.offset, 0), characterCount)
                return MouseTextSelectionEndpoint(pageIndex: pageIndex, lowerOffset: offset, upperOffset: offset)
            }
        }

        return nil
    }

    private func mouseTextSelectionCharacterEndpoint(
        pointOnPage: NSPoint,
        requiresCharacterHit: Bool,
        lines: [VisualLine],
        characterCount: Int
    ) -> MouseTextSelectionEndpoint? {
        guard let line = mouseTextSelectionLine(at: pointOnPage, in: lines) else { return nil }
        if requiresCharacterHit {
            guard mouseTextSelectionLine(line, contains: pointOnPage) else { return nil }
        }

        guard let character = mouseTextSelectionCharacter(at: pointOnPage, in: line) else {
            return nil
        }

        let lowerOffset = min(max(character.sourceIndex, 0), characterCount)
        let upperOffset = min(max(lowerOffset + 1, 0), characterCount)
        return MouseTextSelectionEndpoint(pageIndex: line.pageIndex, lowerOffset: lowerOffset, upperOffset: upperOffset)
    }

    private func mouseTextSelectionCharacter(
        at point: NSPoint,
        in line: VisualLine
    ) -> VisualLineCharacter? {
        let candidates = line.characters.lazy.filter {
            $0.bounds.insetBy(dx: -1.5, dy: -4).contains(point)
        }

        return candidates.min { lhs, rhs in
            let lhsDistance = abs(lhs.centerX - point.x)
            let rhsDistance = abs(rhs.centerX - point.x)
            if abs(lhsDistance - rhsDistance) > 0.5 {
                return lhsDistance < rhsDistance
            }

            return lhs.sourceIndex < rhs.sourceIndex
        }
    }

    private func mouseTextSelectionLine(
        at point: NSPoint,
        in lines: [VisualLine]
    ) -> VisualLine? {
        lines.min { lhs, rhs in
            let lhsVerticalDistance = abs(lhs.midY - point.y)
            let rhsVerticalDistance = abs(rhs.midY - point.y)
            let verticalTolerance = max(2, max(VisualLineGeometry.averageCharacterHeight(in: lhs), VisualLineGeometry.averageCharacterHeight(in: rhs)) * 0.35)

            if abs(lhsVerticalDistance - rhsVerticalDistance) > verticalTolerance {
                return lhsVerticalDistance < rhsVerticalDistance
            }

            let lhsHorizontalDistance = VisualLineGeometry.lineDistanceToX(point.x, lhs)
            let rhsHorizontalDistance = VisualLineGeometry.lineDistanceToX(point.x, rhs)
            if abs(lhsHorizontalDistance - rhsHorizontalDistance) > 0.5 {
                return lhsHorizontalDistance < rhsHorizontalDistance
            }

            return lhs.startOffset < rhs.startOffset
        }
    }

    private func mouseTextSelectionLine(
        _ line: VisualLine,
        contains point: NSPoint
    ) -> Bool {
        guard let first = line.characters.first,
              let last = line.characters.last else {
            return false
        }

        let minY = line.characters.map { $0.centerY - $0.height / 2 }.min() ?? line.midY
        let maxY = line.characters.map { $0.centerY + $0.height / 2 }.max() ?? line.midY
        let verticalSlop = max(8, VisualLineGeometry.averageCharacterHeight(in: line) * 0.35)
        let lineBounds = NSRect(
            x: first.minX,
            y: minY,
            width: max(1, last.maxX - first.minX),
            height: max(1, maxY - minY)
        ).insetBy(dx: -8, dy: -verticalSlop)

        return lineBounds.contains(point)
    }
}
