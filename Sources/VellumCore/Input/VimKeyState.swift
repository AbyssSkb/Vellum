struct VimKeyState {
    enum Prefix: Equatable {
        case go, visual, innerObject
        case fold(Int), invalidFold
    }

    var pendingKey: Prefix?
    private(set) var numericPrefix: Int?
    var hasPendingInput: Bool { pendingKey != nil || numericPrefix != nil }

    mutating func clearPendingInput() {
        numericPrefix = nil
        pendingKey = nil
    }

    // Page addresses can exceed the repeat limit. Saturate while accumulating
    // digits, then apply the command's own bound when the prefix is consumed.
    mutating func handleNumericPrefixKey(_ key: String, limit: Int = .max) -> Bool {
        guard key.utf8.count == 1, let byte = key.utf8.first, (48...57).contains(byte) else { return false }
        let digit = Int(byte - 48)
        guard digit != 0 || numericPrefix != nil else { return false }
        let value = numericPrefix ?? 0
        numericPrefix = value > (Int.max - digit) / 10 ? limit : min(value * 10 + digit, limit)
        pendingKey = nil
        return true
    }

    mutating func consumeNumericPrefix() -> Int? {
        defer { numericPrefix = nil }
        return numericPrefix
    }
}
