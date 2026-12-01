import Foundation
import Network

struct AIProviderEndpoint {
    let url: URL
    let origin: String

    init?(_ address: String) {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url)
    }

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(),
              let authorityHost = url.host(percentEncoded: true)?.lowercased(), !authorityHost.isEmpty, !authorityHost.contains("%"),
              url.user == nil, url.password == nil else { return nil }
        // Foundation can return an IPv6 literal with or without brackets.
        let host = authorityHost.hasPrefix("[") && authorityHost.hasSuffix("]")
            ? String(authorityHost.dropFirst().dropLast()) : authorityHost
        guard scheme == "https" || (scheme == "http" && Self.isLoopback(host)) else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { return nil }
        self.url = url
        self.origin = "\(scheme)://\(host.contains(":") ? "[\(host)]" : host):\(port)"
    }

    private static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" || host == "localhost." { return true }
        if host.contains(":") { return IPv6Address(host) == .loopback }
        return IPv4Address(host)?.rawValue.first == 127
    }
}
