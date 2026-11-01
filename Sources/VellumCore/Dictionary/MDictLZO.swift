import Foundation

// LZO1X decoding adapted from lzokay-rs: https://github.com/encounter/lzokay-rs
enum MDictLZO {
    static func decompress(_ data: Data, size: Int) throws -> Data {
        guard size >= 0, size <= 128 * 1_024 * 1_024 else { throw DictionaryError.invalidArchive }
        let input = [UInt8](data)
        guard input.count >= 3 else { throw DictionaryError.invalidArchive }
        var output = [UInt8](repeating: 0, count: size)
        var inputOffset = 0, outputOffset = 0, state = 0

        func byte() throws -> Int {
            guard inputOffset < input.count else { throw DictionaryError.invalidArchive }
            defer { inputOffset += 1 }
            return Int(input[inputOffset])
        }
        func word() throws -> Int {
            let low = try byte(), high = try byte()
            return low | (high << 8)
        }
        func literals(_ count: Int) throws {
            guard count >= 0, count <= input.count - inputOffset, count <= size - outputOffset else {
                throw DictionaryError.invalidArchive
            }
            if count > 0 { output.replaceSubrange(outputOffset..<(outputOffset + count), with: input[inputOffset..<(inputOffset + count)]) }
            inputOffset += count
            outputOffset += count
        }
        func extended(_ base: Int) throws -> Int {
            var result = base
            while true {
                let next = try byte()
                let addition = next == 0 ? 255 : next
                guard addition <= size, result <= size - addition else { throw DictionaryError.invalidArchive }
                result += addition
                if next != 0 { return result }
            }
        }
        var instruction = try byte()
        if instruction >= 22 {
            try literals(instruction - 17)
            state = 4
        } else if instruction >= 18 {
            state = instruction - 17
            try literals(state)
        }
        while true {
            if inputOffset > 1 || state > 0 { instruction = try byte() }
            var length: Int, distance: Int, nextState: Int
            if instruction & 0xc0 != 0 {
                let next = try byte()
                distance = (next << 3) + ((instruction >> 2) & 7) + 1
                length = (instruction >> 5) + 1
                nextState = instruction & 3
            } else if instruction & 0x20 != 0 {
                length = (instruction & 31) + 2
                if length == 2 { length = try extended(33) }
                let raw = try word()
                distance = (raw >> 2) + 1
                nextState = raw & 3
            } else if instruction & 0x10 != 0 {
                length = (instruction & 7) + 2
                if length == 2 { length = try extended(9) }
                let raw = try word()
                let base = ((instruction & 8) << 11) + (raw >> 2)
                if base == 0 {
                    guard length == 3, inputOffset == input.count, outputOffset == size else {
                        throw DictionaryError.invalidArchive
                    }
                    return Data(output)
                }
                distance = base + 16_384
                nextState = raw & 3
            } else if state == 0 {
                length = instruction + 3
                if length == 3 { length = try extended(18) }
                try literals(length)
                state = 4
                continue
            } else {
                let tail = try byte()
                distance = (instruction >> 2) + (tail << 2) + (state == 4 ? 2049 : 1)
                length = state == 4 ? 3 : 2
                nextState = instruction & 3
            }
            guard distance > 0, distance <= outputOffset, length <= size - outputOffset else {
                throw DictionaryError.invalidArchive
            }
            for index in 0..<length { output[outputOffset + index] = output[outputOffset - distance + index] }
            outputOffset += length
            try literals(nextState)
            state = nextState
        }
    }
}
