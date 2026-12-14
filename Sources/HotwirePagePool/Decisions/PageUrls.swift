import Foundation

/// Whether two addresses are the same page: the same host and path, ignoring a
/// trailing slash, with the same query apart from the parameters the site said to ignore, in any order.
func samePage(_ left: String?, _ right: String?) -> Bool {
    guard let left, let right else { return false }
    return pageKey(left) == pageKey(right)
}

/// Whether `url` is `address` or a page under it on the same site, as `/timesheets/me/2026-10-28` is under `/timesheets/me`.
func isUnder(_ url: String, _ address: String?) -> Bool {
    guard let address, let base = URLComponents(string: address), let page = URLComponents(string: url),
          base.host?.lowercased() == page.host?.lowercased() else { return false }
    var basePath = base.path
    while basePath.hasSuffix("/") { basePath.removeLast() }
    var path = page.path
    while path.hasSuffix("/") { path.removeLast() }
    // Every page would be under the site's root.
    guard !basePath.isEmpty else { return path.isEmpty }
    return path == basePath || path.hasPrefix(basePath + "/")
}

private func pageKey(_ url: String) -> String {
    guard let components = URLComponents(string: url) else { return url }
    let items = components.queryItems ?? []
    let names = Set(items.map(\.name)).subtracting(PagePoolSettings.site.ignoredQueryParams).sorted()
    let query = names.map { name in
        "\(name)=\(items.filter { $0.name == name }.map { $0.value ?? "" }.joined(separator: ","))"
    }.joined(separator: "&")
    var path = components.path
    while path.hasSuffix("/") { path.removeLast() }
    return "\(components.host ?? "")\(path)?\(query)"
}

/// Whether `url` is on the app's own origin. Any frame inside a
/// page can post a message to the pool, so addresses are checked.
func isAppUrl(_ url: String) -> Bool {
    PagePoolSettings.isAppUrl(url)
}

func isAppSite(scheme: String, host: String, port: Int) -> Bool {
    PagePoolSettings.isAppSite(scheme: scheme, host: host, port: port)
}

/// Whether `url` signs the user in. These addresses carry the user's token, so they are never logged or saved.
func isSignInAddress(_ url: String) -> Bool {
    guard let path = URLComponents(string: url)?.path else { return false }
    return PagePoolSettings.site.signInPaths.contains { path.contains($0) }
}

/// The page's own Turbo can only visit its own site. A web view with no web
/// page yet counts as the same site, leaving the page's own script to answer.
func sameSite(_ shownAt: URL?, _ url: URL) -> Bool {
    guard let from = shownAt, from.scheme == "https" || from.scheme == "http" else { return true }
    return from.scheme == url.scheme && from.host?.lowercased() == url.host?.lowercased() && from.port == url.port
}
