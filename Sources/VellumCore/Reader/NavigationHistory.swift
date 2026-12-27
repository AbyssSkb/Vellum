import Foundation

struct NavigationHistory {
    enum Direction { case back, forward }

    var back: [ReaderSnapshot] = []
    var forward: [ReaderSnapshot] = []

    mutating func record(_ source: ReaderSnapshot) {
        forward.removeAll(keepingCapacity: true)
        if let last = back.last, Self.sameLocation(last, source) { return }
        Self.append(source, to: &back)
    }

    mutating func move(_ direction: Direction, from current: ReaderSnapshot?) -> ReaderSnapshot? {
        switch direction {
        case .back:
            guard let target = back.popLast() else { return nil }
            if let current { Self.append(current, to: &forward) }
            return target
        case .forward:
            guard let target = forward.popLast() else { return nil }
            if let current { Self.append(current, to: &back) }
            return target
        }
    }

    private static func append(_ position: ReaderSnapshot, to stack: inout [ReaderSnapshot]) {
        stack.append(position)
        if stack.count > 100 { stack.removeFirst(stack.count - 100) }
    }

    static func sameLocation(_ lhs: ReaderSnapshot, _ rhs: ReaderSnapshot) -> Bool {
        lhs.pageIndex == rhs.pageIndex
            && abs(lhs.pointOnPage.x - rhs.pointOnPage.x) < 2
            && abs(lhs.pointOnPage.y - rhs.pointOnPage.y) < 2
    }
}
