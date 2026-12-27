import Foundation

struct SearchResultLocation: Equatable {
    var pageIndex: Int
    var boundsInDisplay: NSRect
    var documentOrder: Int
}

struct SearchTextMatch: Hashable {
    let pageIndex: Int
    let range: NSRange
}

enum SearchTextFinder {
    static func matches(in text: String, term: String) -> [NSRange] {
        guard !term.isEmpty else { return [] }

        let haystack = text as NSString
        var matches: [NSRange] = []
        var searchRange = NSRange(location: 0, length: haystack.length)

        while searchRange.length > 0 {
            let foundRange = haystack.range(
                of: term,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchRange
            )
            guard foundRange.location != NSNotFound, foundRange.length > 0 else { break }

            matches.append(foundRange)

            let nextLocation = foundRange.location + foundRange.length
            guard nextLocation < haystack.length else { break }
            searchRange = NSRange(
                location: nextLocation,
                length: haystack.length - nextLocation
            )
        }

        return matches
    }
}

extension SearchResultLocation {
    static func orderedIndices(_ locations: [SearchResultLocation]) -> [Int] {
        let topToBottom = locations.indices.sorted {
            let lhs = locations[$0]
            let rhs = locations[$1]
            if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
            if lhs.boundsInDisplay.midY != rhs.boundsInDisplay.midY {
                return lhs.boundsInDisplay.midY > rhs.boundsInDisplay.midY
            }
            return lhs.documentOrder < rhs.documentOrder
        }
        var ordered: [Int] = []
        var rowStart = 0
        while rowStart < topToBottom.count {
            let first = locations[topToBottom[rowStart]]
            var rowEnd = rowStart + 1
            // Anchor each row to its topmost result; pairwise tolerance is not transitive.
            while rowEnd < topToBottom.count {
                let next = locations[topToBottom[rowEnd]]
                guard next.pageIndex == first.pageIndex,
                      first.boundsInDisplay.midY - next.boundsInDisplay.midY <= 2 else { break }
                rowEnd += 1
            }
            ordered.append(contentsOf: topToBottom[rowStart..<rowEnd].sorted {
                let lhs = locations[$0]
                let rhs = locations[$1]
                if lhs.boundsInDisplay.minX != rhs.boundsInDisplay.minX {
                    return lhs.boundsInDisplay.minX < rhs.boundsInDisplay.minX
                }
                return lhs.documentOrder < rhs.documentOrder
            })
            rowStart = rowEnd
        }
        return ordered
    }
}

struct SearchAnchor: Equatable {
    var pageIndex: Int
    var pointInDisplay: NSPoint
}

enum SearchResultNavigator {
    enum Direction {
        case next
        case previous
    }

    static func firstIndex(atOrAfter anchor: SearchAnchor, in locations: [SearchResultLocation]) -> Int? {
        locations.firstIndex { isAtOrAfterAnchor($0, anchor: anchor) }
    }

    static func lastIndex(beforeOrAt anchor: SearchAnchor, in locations: [SearchResultLocation]) -> Int? {
        locations.lastIndex { isBeforeOrAtAnchor($0, anchor: anchor) }
    }

    static func resolvedAnchoredMoveIndex(
        anchoredIndex: Int?,
        activeIndex: Int?,
        resultCount: Int,
        direction: Direction
    ) -> Int? {
        guard resultCount > 0 else { return nil }
        guard let anchoredIndex else { return activeIndex ?? 0 }
        guard anchoredIndex == activeIndex else { return anchoredIndex }

        switch direction {
        case .next:
            return (anchoredIndex + 1) % resultCount
        case .previous:
            return (anchoredIndex + resultCount - 1) % resultCount
        }
    }

    private static func isAtOrAfterAnchor(_ location: SearchResultLocation, anchor: SearchAnchor) -> Bool {
        if location.pageIndex != anchor.pageIndex {
            return location.pageIndex > anchor.pageIndex
        }

        let verticalTolerance: CGFloat = 2
        if location.boundsInDisplay.maxY < anchor.pointInDisplay.y - verticalTolerance {
            return true
        }

        let sameLine = location.boundsInDisplay.minY <= anchor.pointInDisplay.y + verticalTolerance
            && location.boundsInDisplay.maxY >= anchor.pointInDisplay.y - verticalTolerance
        if sameLine {
            return location.boundsInDisplay.midX >= anchor.pointInDisplay.x
        }

        return false
    }

    private static func isBeforeOrAtAnchor(_ location: SearchResultLocation, anchor: SearchAnchor) -> Bool {
        if location.pageIndex != anchor.pageIndex {
            return location.pageIndex < anchor.pageIndex
        }

        let verticalTolerance: CGFloat = 2
        if location.boundsInDisplay.minY > anchor.pointInDisplay.y + verticalTolerance {
            return true
        }

        let sameLine = location.boundsInDisplay.minY <= anchor.pointInDisplay.y + verticalTolerance
            && location.boundsInDisplay.maxY >= anchor.pointInDisplay.y - verticalTolerance
        if sameLine {
            return location.boundsInDisplay.midX <= anchor.pointInDisplay.x
        }

        return false
    }
}
