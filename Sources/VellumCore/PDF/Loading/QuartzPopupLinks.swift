import Foundation

// Quartz can write four objects for one linked pair: the page lists H and P,
// but H points to P′ and P points to H′, with H′ and P′ linked to each other.
// Only edit the two object numbers in a freshly staged, unencrypted Quartz PDF.
// Never change the file length, the xref offsets, strings, or appearance streams.
enum QuartzPopupLinks {
    private static let invalid = PDFAnnotationPersistence.SaveError.unreadable

    static func repair(in staged: URL) throws {
        let data = try Data(contentsOf: staged, options: .alwaysMapped)
        let patches = try data.withUnsafeBytes { bytes in
            try Table(bytes).patches()
        }
        guard !patches.isEmpty else { throw invalid }
        let file = try FileHandle(forUpdating: staged)
        defer { try? file.close() }
        for (range, number) in patches {
            let digits = String(number)
            guard digits.utf8.count <= range.count else { throw invalid }
            try file.seek(toOffset: UInt64(range.lowerBound))
            try file.write(contentsOf: Data(digits.padding(toLength: range.count, withPad: " ", startingAt: 0).utf8))
        }
    }

    private struct Reference {
        let number: Int
        let digits: Range<Int>
    }

    // Quartz's full-page writer uses one classic, generation-zero cross-reference
    // table and indirect annotation arrays. Do not guess offsets for other formats.
    private struct Table {
        let bytes: UnsafeRawBufferPointer
        let start: Int
        let count: Int

        init(_ bytes: UnsafeRawBufferPointer) throws {
            self.bytes = bytes
            var tail = Cursor(bytes: bytes, position: max(0, bytes.count - 64))
            while !tail.take("startxref") {
                guard tail.position < bytes.count else { throw invalid }
                tail.position += 1
            }
            guard let offset = tail.integer(), offset < bytes.count else { throw invalid }
            var header = Cursor(bytes: bytes, position: offset)
            guard header.take("xref"), header.integer() == 0, let count = header.integer() else { throw invalid }
            header.skipSpaces()
            start = header.position
            guard count > 1, count <= (bytes.count - start) / 20 else { throw invalid }
            self.count = count
        }

        func object(_ id: Int) -> Cursor? {
            guard id > 0, id < count else { return nil }
            var entry = Cursor(bytes: bytes, position: start + 20 * id)
            guard let offset = entry.integer(), offset < start, entry.take("00000 n") else { return nil }
            var object = Cursor(bytes: bytes, position: offset)
            guard object.integer() == id, object.take("0 obj") else { return nil }
            return object
        }

        func patches() throws -> [Range<Int>: Int] {
            var result: [Range<Int>: Int] = [:]
            for id in 1..<count {
                guard var page = object(id), page.take("<<"), page.take("/Type /Page "),
                      let array = page.reference(for: "/Annots"),
                      var list = object(array.number), list.take("[") else { continue }
                var highlights: [Int: Reference] = [:]
                var popups: [Int: (Int, Reference)] = [:]
                while let item = list.reference() {
                    guard var annotation = object(item.number), annotation.take("<<"),
                          var subtype = annotation.value(for: "/Subtype") else { continue }
                    if subtype.take("/Highlight"), let link = annotation.reference(for: "/Popup") {
                        highlights[item.number] = link
                    } else if subtype.take("/Popup"), let parent = annotation.reference(for: "/Parent") {
                        guard popups.updateValue((item.number, parent), forKey: parent.number) == nil else { throw invalid }
                    }
                }
                guard list.take("]") else { continue }
                for (owner, link) in highlights where popups[owner] == nil {
                    guard var popupCopy = object(link.number), popupCopy.take("<<"),
                          let parent = popupCopy.reference(for: "/Parent"), highlights[parent.number] == nil,
                          let (popup, reverse) = popups[parent.number], popup != link.number,
                          var ownerCopy = object(parent.number), ownerCopy.take("<<"),
                          ownerCopy.reference(for: "/Popup")?.number == link.number else { continue }
                    guard result.updateValue(popup, forKey: link.digits) == nil,
                          result.updateValue(owner, forKey: reverse.digits) == nil else { throw invalid }
                }
            }
            return result
        }
    }

    private struct Cursor {
        let bytes: UnsafeRawBufferPointer
        var position: Int

        mutating func skipSpaces() {
            while position < bytes.count, bytes[position] <= 32 { position += 1 }
        }

        mutating func take(_ literal: String) -> Bool {
            skipSpaces()
            guard bytes[position...].starts(with: literal.utf8) else { return false }
            position += literal.utf8.count
            return true
        }

        mutating func integer() -> Int? {
            skipSpaces()
            let start = position
            var value = 0
            while position < bytes.count, (48...57).contains(bytes[position]) {
                guard position - start < 10 else { return nil }
                value = value * 10 + Int(bytes[position] - 48)
                position += 1
            }
            return position > start ? value : nil
        }

        mutating func reference() -> Reference? {
            skipSpaces()
            let start = position
            guard let number = integer() else { return nil }
            let digits = start..<position
            guard take("0 R") else { return nil }
            return Reference(number: number, digits: digits)
        }

        func reference(for key: String) -> Reference? {
            var field = value(for: key)
            return field?.reference()
        }

        // Inspect only top-level dictionary keys. A note can itself contain
        // strings like "/Parent 9 0 R", escaped parentheses, or nested metadata.
        func value(for key: String) -> Cursor? {
            var cursor = self
            var depth = 0
            while cursor.position < bytes.count {
                if cursor.take("(") {
                    var level = 1
                    while level > 0, cursor.position < bytes.count {
                        let byte = bytes[cursor.position]
                        cursor.position += 1
                        if byte == 92, cursor.position < bytes.count { cursor.position += 1 }
                        if byte == 40 { level += 1 }
                        if byte == 41 { level -= 1 }
                    }
                } else if cursor.take("<<") || cursor.take("[") {
                    depth += 1
                } else if cursor.take(">>") || cursor.take("]") {
                    guard depth > 0 else { return nil }
                    depth -= 1
                } else if depth == 0, cursor.take(key) {
                    if cursor.position < bytes.count, bytes[cursor.position] <= 32 { return cursor }
                } else {
                    cursor.position += 1
                }
            }
            return nil
        }
    }
}
