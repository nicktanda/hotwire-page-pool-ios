import Foundation

enum PageScripts {
    /// `firstShow` is for a page loaded ahead that the person is seeing for the first time.
    static func shown(firstShow: Bool = false) -> String {
        "window.__pagePoolShown && window.__pagePoolShown(\(firstShow))"
    }

    /// Tells the page on screen whether it is being left for a page loading behind it, so it holds its own refreshes meanwhile.
    static func leaving(_ leaving: Bool) -> String {
        "window.__pagePoolLeaving && window.__pagePoolLeaving(\(leaving))"
    }

    /// Tells the page the app won't reload it after all, though it said it would, so it keeps what it still owes.
    static let reloadTurnedDown = "window.__pagePoolReloadTurnedDown && window.__pagePoolReloadTurnedDown()"

    static let notLoadingAhead = "window.__pagePoolLoadingAhead = false"

    /// The app takes every back from the page on screen, so whether there's a
    /// page behind only decides where the page header's back arrow goes.
    struct Answers: Equatable {
        let current: Int
        let pendingLoad: Bool
        let switchedOn: Bool
        let canGoBack: Bool
        var justLeft: Int?
        var justLeftUntil: TimeInterval = 0

        func script(for hostId: Int, now: TimeInterval) -> String {
            let leftFor = hostId == justLeft ? max(0, Int(((justLeftUntil - now) * 1000).rounded())) : 0
            let scope = PageScripts.quoted(PagePoolSettings.site.scope)
            let state = "{\"current\":\(hostId == current),\"pendingLoad\":\(pendingLoad),\"switchedOn\":\(switchedOn),\"canGoBack\":\(canGoBack),\"justLeftFor\":\(leftFor),\"scope\":\(scope)}"
            return "window.PagePool && window.PagePool.__setState && window.PagePool.__setState(\(state))"
        }
    }

    static var appOrigin: String {
        "window.__pagePoolAppOrigin = \(quoted(PagePoolSettings.origin ?? ""));"
    }

    /// A visit showing a cached copy of its own page also counts as settled,
    /// since that copy is what shows while the fresh page loads.
    static let visitSettled = """
    (function() { var visit = window.Turbo && Turbo.navigator.currentVisit;
      if (!visit || visit.state !== 'started') return true;
      return document.documentElement.hasAttribute('data-turbo-preview') && visit.location.href === window.location.href; })()
    """

    /// Visits `url` with the page's own Turbo, as a replace, without its saved
    /// copy. The script returns false when the page has no Turbo ready, such as
    /// an error page. Out of sight, page-pool.js skips the view transition,
    /// because nobody would see it and Turbo waits for it to finish before rendering.
    static func visitInPlace(_ url: String, outOfSight: Bool = false, ahead: Bool = false) -> String {
        let target = quoted(url)
        let noTransition = !outOfSight ? "" : "  window.__pagePoolSkipViewTransitions && window.__pagePoolSkipViewTransitions();"
        return """
        (function() {
          if (!(window.turboNative && window.Turbo)) return false;
          window.__pagePoolLoadingAhead = \(ahead);
        \(noTransition)
          window.__resetInPageSteps && window.__resetInPageSteps();
          var target = new URL(\(target), document.baseURI); target.hash = '';
          Turbo.session.view.snapshotCache.evict(target.href);
          turboNative.visitLocationWithOptionsAndRestorationIdentifier(\(target), { action: 'replace' }, Turbo.navigator.restorationIdentifier);
          return true;
        })()
        """
    }

    /// Written as JSON, so no quote, backslash or line break can end a string early.
    static func quotedList(_ values: [String]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: values)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    static func quoted(_ value: String) -> String {
        let quoted = String(quotedList([value]).dropFirst().dropLast())
        return quoted.isEmpty ? "\"\"" : quoted
    }
}
