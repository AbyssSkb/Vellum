import Foundation
import CoreFoundation
import zlib

public enum DictionaryError: Error, Equatable {
    case dictionaryNotFound
    case unsupportedVersion
    case encryptedArchive
    case dictionaryPasscodeRequired
    case invalidDictionaryPasscode
    case unsupportedEncoding
    case unsupportedCompression
    case invalidArchive
    case invalidResourcePath
    case redirectLoop
    case unreadableFile
}

// Format layouts: https://github.com/lonelam/mdictlib/tree/v0.2.8/src/format
final class MDictArchive {
    struct ReadBudget {
        var records = 1_024
        var bytes = 64 * 1_024 * 1_024
        var decompressedBytes = 64 * 1_024 * 1_024
        // Share large blocks across redirects, but release them with the lookup.
        var largeBlock: (archive: MDictArchive, index: Int, data: Data)?
    }

    private struct Key {
        let text: String
        let offset: Int
        var end: Int = 0
        var next = -1
    }

    private struct Block {
        let fileOffset: Int
        let compressedSize: Int
        let offset: Int
        let size: Int
    }

    private let file: FileHandle
    private let fileSize: Int
    private let encoding: String.Encoding
    private let caseSensitive: Bool
    private let stripKey: Bool
    private let isResource: Bool
    private var keys: [Key] = []
    private var firstKey: [String: Int] = [:]
    private var blocks: [Block] = []
    private var cachedBlock: (index: Int, data: Data)?

    private static let maximumBlockSize = 64 * 1_024 * 1_024
    private static let maximumIndexSize = 128 * 1_024 * 1_024
    private static let ignoredKeyCharacters = CharacterSet(charactersIn: "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~ ")
        .union(.whitespacesAndNewlines)

    init(url: URL, isResource: Bool = false, passcode: MDictPasscode? = nil) throws {
        do {
            file = try FileHandle(forReadingFrom: url)
            let size = try file.seekToEnd()
            guard let size = Int(exactly: size) else { throw DictionaryError.invalidArchive }
            fileSize = size
        } catch let error as DictionaryError {
            throw error
        } catch {
            throw DictionaryError.unreadableFile
        }
        self.isResource = isResource

        var length = BinaryReader(try Self.read(file, fileSize: fileSize, offset: 0, count: 4))
        let headerLength = try length.number(4)
        guard headerLength > 0, headerLength <= 16 * 1_024 * 1_024 else { throw DictionaryError.invalidArchive }
        let headerData = try Self.read(file, fileSize: fileSize, offset: 4, count: headerLength)
        var headerChecksum = BinaryReader(try Self.read(file, fileSize: fileSize, offset: 4 + headerLength, count: 4))
        guard try headerChecksum.number(4, littleEndian: true) == Self.checksum(headerData),
              let header = String(data: headerData, encoding: .utf16LittleEndian) else {
            throw DictionaryError.invalidArchive
        }
        let attributes = Self.attributes(in: header)
        let version = attributes["generatedbyengineversion"]?.split(separator: ".").first
        guard version == "1" || version == "2" else {
            throw DictionaryError.unsupportedVersion
        }
        let isV2 = version == "2"
        let numberWidth = isV2 ? 8 : 4
        let encrypted = attributes["encrypted", default: "No"].lowercased()
        let encryption: Int
        switch encrypted {
        case "no", "0": encryption = 0
        case "yes", "1": encryption = 1
        case "2": encryption = 2
        case "3": encryption = 3
        default: throw DictionaryError.encryptedArchive
        }
        guard isV2 || encryption == 0 else { throw DictionaryError.encryptedArchive }
        if encryption & 1 != 0, passcode == nil { throw DictionaryError.dictionaryPasscodeRequired }
        let declaredEncoding = attributes["encoding", default: "UTF-8"]
            .uppercased().replacingOccurrences(of: "-", with: "")
        if isResource || declaredEncoding == "UTF16" || declaredEncoding == "UTF16LE" {
            encoding = .utf16LittleEndian
        } else if declaredEncoding == "UTF8" {
            encoding = .utf8
        } else if ["GBK", "GB2312"].contains(declaredEncoding) {
            encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GBK_95.rawValue)))
        } else if declaredEncoding == "GB18030" {
            encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        } else if declaredEncoding == "BIG5" {
            encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        } else {
            throw DictionaryError.unsupportedEncoding
        }
        caseSensitive = attributes["keycasesensitive"]?.lowercased() == "yes"
        stripKey = !isResource && attributes["stripkey"]?.lowercased() == "yes"

        var position = 8 + headerLength
        let keyHeaderLength = numberWidth * (isV2 ? 5 : 4)
        var keyHeaderData = try read(offset: position, count: keyHeaderLength)
        if encryption & 1 != 0, let passcode {
            MDictHeaderCipher.decrypt(&keyHeaderData, passcode: passcode)
        }
        position += keyHeaderLength
        var summaryTerminated = isV2
        if isV2 {
            let checksumData = try read(offset: position, count: 4)
            var keyChecksum = BinaryReader(checksumData)
            if try keyChecksum.number(4) != Self.checksum(keyHeaderData) {
                keyChecksum = BinaryReader(checksumData)
                guard try keyChecksum.number(4, littleEndian: true) == Self.checksum(keyHeaderData) else {
                    throw encryption & 1 != 0 ? DictionaryError.invalidDictionaryPasscode : DictionaryError.invalidArchive
                }
                summaryTerminated = false
            }
            position += 4
        }
        var keyHeader = BinaryReader(keyHeaderData)
        let keyBlockCount = try keyHeader.number(numberWidth)
        let entryCount = try keyHeader.number(numberWidth)
        let keyIndexSize = isV2 ? try keyHeader.number(numberWidth) : 0
        let keyIndexCompressedSize = try keyHeader.number(numberWidth)
        let keyBlocksSize = try keyHeader.number(numberWidth)
        guard keyBlockCount <= fileSize / 8, entryCount <= 5_000_000,
              keyIndexSize <= Self.maximumIndexSize, keyIndexCompressedSize <= Self.maximumIndexSize else {
            throw DictionaryError.invalidArchive
        }
        let indexData = isV2
            ? try decode(offset: position, compressedSize: keyIndexCompressedSize, size: keyIndexSize, encrypted: encryption & 2 != 0)
            : try read(offset: position, count: keyIndexCompressedSize)
        var index = BinaryReader(indexData)
        position += keyIndexCompressedSize
        let keyBlocksStart = position
        let width = encoding == .utf16LittleEndian ? 2 : 1
        var keyBlocks: [(count: Int, compressedSize: Int, size: Int)] = []
        var keyCount = 0
        var keyTableSize = 0
        for _ in 0..<keyBlockCount {
            let count = try index.number(numberWidth)
            let firstLength = try index.number(isV2 ? 2 : 1)
            try index.skip(firstLength * width)
            if summaryTerminated { try index.skipTerminator(width) }
            let lastLength = try index.number(isV2 ? 2 : 1)
            try index.skip(lastLength * width)
            if summaryTerminated { try index.skipTerminator(width) }
            let compressedSize = try index.number(numberWidth)
            let size = try index.number(numberWidth)
            guard count <= entryCount - keyCount,
                  size <= Self.maximumIndexSize - keyTableSize else { throw DictionaryError.invalidArchive }
            keyCount += count
            keyTableSize += size
            keyBlocks.append((count, compressedSize, size))
        }
        guard index.isAtEnd, keyCount == entryCount else { throw DictionaryError.invalidArchive }
        keys.reserveCapacity(entryCount)
        for block in keyBlocks {
            var keyBlock = BinaryReader(try decode(offset: position, compressedSize: block.compressedSize, size: block.size))
            position = try Self.add(position, block.compressedSize)
            for _ in 0..<block.count {
                let offset = try keyBlock.number(numberWidth)
                let text = try keyBlock.string(encoding: encoding, width: width)
                guard keys.last.map({ $0.offset <= offset }) ?? true else { throw DictionaryError.invalidArchive }
                keys.append(Key(text: text, offset: offset))
            }
            guard keyBlock.isAtEnd else { throw DictionaryError.invalidArchive }
        }
        guard position - keyBlocksStart == keyBlocksSize else { throw DictionaryError.invalidArchive }

        var recordHeader = BinaryReader(try read(offset: position, count: numberWidth * 4))
        let recordBlockCount = try recordHeader.number(numberWidth)
        let recordEntryCount = try recordHeader.number(numberWidth)
        let recordIndexSize = try recordHeader.number(numberWidth)
        let recordBlocksSize = try recordHeader.number(numberWidth)
        guard recordBlockCount <= Self.maximumIndexSize / (numberWidth * 2),
              recordEntryCount == entryCount, recordIndexSize == recordBlockCount * numberWidth * 2 else {
            throw DictionaryError.invalidArchive
        }
        position += numberWidth * 4
        var recordIndex = BinaryReader(try read(offset: position, count: recordIndexSize))
        position += recordIndexSize
        let recordBlocksStart = position
        var recordOffset = 0
        for _ in 0..<recordBlockCount {
            let compressedSize = try recordIndex.number(numberWidth)
            let size = try recordIndex.number(numberWidth)
            guard compressedSize >= 8, compressedSize <= Self.maximumBlockSize,
                  size > 0, size <= Self.maximumBlockSize else { throw DictionaryError.invalidArchive }
            let end = try Self.add(position, compressedSize)
            guard end <= fileSize else { throw DictionaryError.invalidArchive }
            blocks.append(Block(fileOffset: position, compressedSize: compressedSize, offset: recordOffset, size: size))
            position = end
            recordOffset = try Self.add(recordOffset, size)
        }
        guard position - recordBlocksStart == recordBlocksSize,
              keys.last.map({ $0.offset <= recordOffset }) ?? true else { throw DictionaryError.invalidArchive }
        // Link equal normalized words in file order. Most words have one entry;
        // they need neither a second spelling index nor a heap array per spelling.
        var recordEnd = recordOffset
        for ordinal in keys.indices.reversed() {
            if ordinal + 1 < keys.count, keys[ordinal].offset < keys[ordinal + 1].offset {
                recordEnd = keys[ordinal + 1].offset
            }
            keys[ordinal].end = recordEnd
            let normalized = normalize(keys[ordinal].text)
            keys[ordinal].next = firstKey.updateValue(ordinal, forKey: normalized) ?? -1
        }
    }

    deinit { try? file.close() }

    func entries(for text: String, budget: inout ReadBudget) throws -> [(word: String, data: Data)] {
        guard let first = firstKey[normalize(text)] else { return [] }
        // Exact MDX spellings take precedence. MDD paths always match all aliases.
        var ordinal = first
        if !isResource {
            while ordinal >= 0 && keys[ordinal].text != text { ordinal = keys[ordinal].next }
        }
        let exact = !isResource && ordinal >= 0
        if !exact { ordinal = first }
        let start = ordinal
        var count = 0
        while ordinal >= 0 {
            let key = keys[ordinal]
            if !exact || key.text == text {
                let size = key.end - key.offset
                guard count < budget.records, size <= budget.bytes else { throw DictionaryError.invalidArchive }
                budget.bytes -= size
                count += 1
            }
            ordinal = key.next
        }
        budget.records -= count
        var result: [(word: String, data: Data)] = []
        result.reserveCapacity(count)
        ordinal = start
        while ordinal >= 0 {
            let key = keys[ordinal]
            if !exact || key.text == text {
                result.append((key.text, try record(at: ordinal, budget: &budget)))
            }
            ordinal = key.next
        }
        return result
    }

    func text(from data: Data) throws -> String {
        guard let text = String(data: data, encoding: encoding) else { throw DictionaryError.invalidArchive }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
    }

    private func normalize(_ text: String) -> String {
        if isResource {
            return text.replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        }
        let text = caseSensitive ? text : text.lowercased()
        return stripKey ? String(text.unicodeScalars.filter { !Self.ignoredKeyCharacters.contains($0) }) : text
    }

    private func record(at ordinal: Int, budget: inout ReadBudget) throws -> Data {
        let key = keys[ordinal]
        guard key.end - key.offset <= Self.maximumBlockSize else { throw DictionaryError.invalidArchive }
        var result = Data()
        result.reserveCapacity(key.end - key.offset)
        var lower = 0
        var upper = blocks.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if blocks[middle].offset + blocks[middle].size <= key.offset { lower = middle + 1 }
            else { upper = middle }
        }
        var index = lower
        while index < blocks.count, blocks[index].offset < key.end {
            let block = blocks[index]
            let data: Data
            if let cachedBlock, cachedBlock.index == index {
                data = cachedBlock.data
            } else if let largeBlock = budget.largeBlock, largeBlock.archive === self, largeBlock.index == index {
                data = largeBlock.data
            } else {
                guard block.size <= budget.decompressedBytes else { throw DictionaryError.invalidArchive }
                budget.decompressedBytes -= block.size
                budget.largeBlock = nil
                cachedBlock = nil
                data = try decode(offset: block.fileOffset, compressedSize: block.compressedSize, size: block.size)
                if block.size <= 4 * 1_024 * 1_024 {
                    cachedBlock = (index, data)
                } else {
                    budget.largeBlock = (self, index, data)
                }
            }
            let start = max(key.offset, block.offset) - block.offset
            let end = min(key.end, block.offset + block.size) - block.offset
            result.append(data[start..<end])
            index += 1
        }
        guard result.count == key.end - key.offset else { throw DictionaryError.invalidArchive }
        return result
    }

    private func read(offset: Int, count: Int) throws -> Data {
        try Self.read(file, fileSize: fileSize, offset: offset, count: count)
    }

    private static func read(_ file: FileHandle, fileSize: Int, offset: Int, count: Int) throws -> Data {
        guard offset >= 0, offset <= fileSize, count >= 0, count <= fileSize - offset,
              count <= maximumIndexSize else { throw DictionaryError.invalidArchive }
        do {
            try file.seek(toOffset: UInt64(offset))
            guard let data = try file.read(upToCount: count), data.count == count else {
                if count == 0 { return Data() }
                throw DictionaryError.invalidArchive
            }
            return data
        } catch let error as DictionaryError {
            throw error
        } catch {
            throw DictionaryError.unreadableFile
        }
    }

    private func decode(offset: Int, compressedSize: Int, size: Int, encrypted: Bool = false) throws -> Data {
        guard compressedSize >= 8, size >= 0, size <= Self.maximumIndexSize,
              compressedSize <= Self.maximumIndexSize else { throw DictionaryError.invalidArchive }
        let packet = try read(offset: offset, count: compressedSize)
        var header = BinaryReader(packet)
        let compression = try header.number(4, littleEndian: true)
        let checksum = try header.number(4)
        var payload = Data(packet.dropFirst(8))
        if encrypted { MDictIndexCipher.decrypt(&payload, checksum: packet[4..<8]) }
        let result: Data
        switch compression {
        case 0:
            guard payload.count == size else { throw DictionaryError.invalidArchive }
            result = payload
        case 1:
            result = try MDictLZO.decompress(payload, size: size)
        case 2:
            var output = Data(count: max(size, 1))
            var outputLength = uLong(size)
            var sourceLength = uLong(payload.count)
            let status = output.withUnsafeMutableBytes { destination in
                payload.withUnsafeBytes { source in
                    uncompress2(destination.bindMemory(to: Bytef.self).baseAddress, &outputLength,
                                source.bindMemory(to: Bytef.self).baseAddress, &sourceLength)
                }
            }
            guard status == Z_OK, outputLength == size, sourceLength == payload.count else {
                throw DictionaryError.invalidArchive
            }
            result = Data(output.prefix(size))
        default:
            throw DictionaryError.unsupportedCompression
        }
        guard Self.checksum(result) == checksum else { throw DictionaryError.invalidArchive }
        return result
    }

    private static func checksum(_ data: Data) -> Int {
        data.withUnsafeBytes { Int(adler32(1, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))) }
    }

    private static func add(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw DictionaryError.invalidArchive }
        return value
    }

    private static func attributes(in header: String) -> [String: String] {
        let expression = try! NSRegularExpression(pattern: "([A-Za-z][A-Za-z0-9_]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
        let string = header as NSString
        return expression.matches(in: header, range: NSRange(location: 0, length: string.length))
            .reduce(into: [:]) { result, match in
                let valueRange = match.range(at: 2).location == NSNotFound ? match.range(at: 3) : match.range(at: 2)
                result[string.substring(with: match.range(at: 1)).lowercased()] = string.substring(with: valueRange)
            }
    }
}

private struct BinaryReader {
    let data: Data
    var offset = 0

    init(_ data: Data) { self.data = data }
    var isAtEnd: Bool { offset == data.count }

    mutating func number(_ width: Int, littleEndian: Bool = false) throws -> Int {
        guard width <= data.count - offset else { throw DictionaryError.invalidArchive }
        var value: UInt64 = 0
        for index in 0..<width {
            let byte = data[offset + (littleEndian ? width - index - 1 : index)]
            value = (value << 8) | UInt64(byte)
        }
        offset += width
        guard let result = Int(exactly: value) else { throw DictionaryError.invalidArchive }
        return result
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= data.count - offset else { throw DictionaryError.invalidArchive }
        offset += count
    }

    mutating func skipTerminator(_ width: Int) throws {
        guard width <= data.count - offset, data[offset..<(offset + width)].allSatisfy({ $0 == 0 }) else {
            throw DictionaryError.invalidArchive
        }
        offset += width
    }

    mutating func string(encoding: String.Encoding, width: Int) throws -> String {
        let start = offset
        while width <= data.count - offset {
            if data[offset] == 0 && (width == 1 || data[offset + 1] == 0) {
                guard let result = String(data: data.subdata(in: start..<offset), encoding: encoding) else {
                    throw DictionaryError.invalidArchive
                }
                offset += width
                return result
            }
            offset += width
        }
        throw DictionaryError.invalidArchive
    }
}
