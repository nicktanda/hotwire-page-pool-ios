import Foundation
import os

/// Records every decision the pool makes, so a report of a wrong or stale page
/// can be traced. Addresses are recorded without their query or fragment, and
/// a sign-in address only as "sign-in", since either can carry a token.
///
/// A `fallback` means the app carried on without part of the pool, such as
/// after a load timed out. A `fault` is a bug in the pool, and tests fail on any.
enum PagePoolEvents {
    private static let log = Logger(subsystem: "hotwire-page-pool", category: "PagePool")

    enum Kind { case fallback, fault }

    static var sink: (String) -> Void = { message in
        #if DEBUG
        PagePoolEvents.log.info("\(message, privacy: .public)")
        #endif
    }

    static var problems: (Kind, String) -> Void = { kind, line in
        switch kind {
        case .fault: PagePoolEvents.log.error("\(line, privacy: .public)")
        case .fallback: PagePoolEvents.log.warning("\(line, privacy: .public)")
        }
    }

    static func record(_ event: String, _ details: (String, Any?)...) {
        sink(describe(event, details))
    }

    static func fallback(_ event: String, _ details: (String, Any?)...) {
        fallback(event, details: details)
    }

    static func fallback(_ event: String, details: [(String, Any?)]) {
        let line = describe(event, details)
        sink(line)
        problems(.fallback, line)
    }

    static func fault(_ event: String, _ details: (String, Any?)...) {
        let line = describe(event, details)
        sink(line)
        problems(.fault, line)
    }

    static func record(_ action: PoolAction, page: String, shownAt: String?) {
        switch action {
        case .show: record("kept page shown", ("page", page), ("url", shownAt))
        case let .load(_, url, create, warm): record("page loaded", ("page", page), ("url", url), ("new", create), ("warm", warm))
        case .cancel: record("load abandoned", ("page", page))
        }
    }

    private static func describe(_ name: String, _ details: [(String, Any?)]) -> String {
        let described = details.map { "\($0.0)=\(safe($0.1))" }.joined(separator: " ")
        return described.isEmpty ? name : "\(name) \(described)"
    }

    private static func safe(_ value: Any?) -> String {
        guard let value else { return "nil" }
        if let url = value as? URL { return safe(url.absoluteString) }
        guard let text = value as? String, text.hasPrefix("https://") || text.hasPrefix("http://") else { return "\(value)" }
        // An address that can't be read could still carry a token, so it isn't recorded.
        guard let components = URLComponents(string: text) else { return "unreadable address" }
        if isSignInAddress(text) { return "sign-in" }
        return "\(components.scheme ?? "https")://\(components.host ?? "")\(components.path)"
    }
}
