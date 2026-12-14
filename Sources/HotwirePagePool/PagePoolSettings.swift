import Foundation

/// The app's own origin, and what the site said about itself in its page-pool-config.
public enum PagePoolSettings {
    struct Site: Equatable {
        var scope = ""
        var sparePath: String?
        var signInPaths: [String] = []
        var ignoredQueryParams: Set<String> = []
    }

    private(set) static var startURL: URL?
    private(set) static var site = Site()

    static func trustOrigin(of url: URL) {
        startURL = url
    }

    static var origin: String? {
        guard let startURL, let scheme = startURL.scheme, let host = startURL.host else { return nil }
        return originString(scheme: scheme, host: host, port: startURL.port)
    }

    static func originString(scheme: String, host: String, port: Int?) -> String {
        let defaultPort = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        let portPart = port.map { defaultPort ? "" : ":\($0)" } ?? ""
        return "\(scheme.lowercased())://\(host.lowercased())\(portPart)"
    }

    static func isAppUrl(_ url: String) -> Bool {
        guard let origin, let components = URLComponents(string: url), let scheme = components.scheme, let host = components.host else { return false }
        return originString(scheme: scheme, host: host, port: components.port) == origin
    }

    static func isAppSite(scheme: String, host: String, port: Int) -> Bool {
        guard let origin else { return false }
        return originString(scheme: scheme, host: host, port: port == 0 ? nil : port) == origin
    }

    static func spareURL() -> URL? {
        guard let sparePath = site.sparePath, let origin else { return nil }
        return URL(string: origin + sparePath)
    }

    static func isInScope(_ path: String) -> Bool {
        !site.scope.isEmpty && path.hasPrefix(site.scope)
    }

    static func read(_ json: String) {
        guard let data = json.data(using: .utf8),
              let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let sparePath = config["sparePath"] as? String
        site = Site(
            scope: config["scope"] as? String ?? "",
            sparePath: sparePath?.hasPrefix("/") == true ? sparePath : nil,
            signInPaths: (config["signInPaths"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty },
            ignoredQueryParams: Set((config["ignoredQueryParams"] as? [Any] ?? []).compactMap { $0 as? String })
        )
    }

    static func reset() {
        startURL = nil
        site = Site()
    }
}
