import Foundation

/// Starts web views out of sight while the app is quiet: the spare first, then the pages the site listed, one at a time
/// and only once the page on screen has finished loading.
///
/// iOS only starts a visit once its web view is in the window, so the web view
/// starting stays in the window, behind the page on screen, until it has loaded.
final class OutOfSight {
    private let pages: PoolPages
    private let options: () -> PagePoolOptions
    private let guarded: Guarded

    var quietDelay = PagePoolRules.quietAfter

    var giveUpAfter = PagePoolRules.outOfSightGiveUp

    var settleWaitLimit = PagePoolRules.settleWaitLimit

    var memoryRest = PagePoolRules.memoryWarningRest

    var spareURL: () -> URL? = { PagePoolSettings.spareURL() }

    private var state: PagePoolState { pages.state }
    private let quietWork: GuardedTimer
    private let giveUpWork: GuardedTimer

    private(set) var starting: Int?

    private var settledPages = Set<Int>()

    private var waitingForSettleSince: TimeInterval?

    private var spareLanded = false

    private var inBackground = false

    /// Set after a long time away until the return check has run, so nothing starts as the page on screen may refresh.
    private var held = false

    private var memoryWarnedAt: TimeInterval?

    private var spareFailedSinceMovedOn = false

    private var letSpareGoForAnotherSite = false

    private var stoppedWaitingFor = Set<Int>()

    private(set) var lookAgainAt: TimeInterval?

    init(pages: PoolPages, options: @escaping () -> PagePoolOptions, guarded: @escaping Guarded) {
        self.pages = pages
        self.options = options
        self.guarded = guarded
        quietWork = GuardedTimer(guarded: guarded)
        giveUpWork = GuardedTimer(guarded: guarded)
        pages.onForget { [unowned self] hostId in
            if hostId == self.starting { self.stopStarting() }
            self.settledPages.remove(hostId)
            self.stoppedWaitingFor.remove(hostId)
        }
    }

    func hasStarted(_ hostId: Int) -> Bool {
        hostId != state.warmHostId || spareLanded
    }

    /// Runs straight away while there's no spare, so the next tap is likely to
    /// find one ready, and otherwise after a pause so it never slows the page that just came forward.
    func whenQuiet() {
        let delay = options().keepsSpare && state.warmHostId == nil ? 0 : quietDelay
        schedule(after: delay)
    }

    /// A page still loading ahead can't progress in the background, so it isn't given up on meanwhile.
    func pause() {
        inBackground = true
        held = false
        quietWork.cancel()
        giveUpWork.cancel()
        lookAgainAt = nil
        waitingForSettleSince = nil
        dropSpare()
    }

    /// With `hold`, nothing new starts until `release()`.
    func resume(hold: Bool) {
        inBackground = false
        held = hold
        if starting != nil { giveUpLater() }
        if !held { whenQuiet() }
    }

    func release() {
        guard held else { return }
        held = false
        whenQuiet()
    }

    func loadingAheadAt(_ url: String) -> Int? {
        guard let starting, state.isUnseen(starting), state.holds(starting, url) else { return nil }
        return starting
    }

    func handOver(_ hostId: Int) {
        guard hostId == starting else { return }
        stopStarting()
    }

    /// No new spare is tried until the person moves on (a tap or back), so a
    /// spare that always fails (no connection, site down) doesn't start a web
    /// view all day, even on a page that live updates keep refreshing.
    func spareFailed(_ hostId: Int) {
        PagePoolEvents.fallback("spare failed to load", ("page", pages.navigatorName(hostId)))
        letSpareGo(hostId, hold: true)
    }

    /// With `hold`, no new spare is tried until the person moves on.
    private func letSpareGo(_ hostId: Int, hold: Bool) {
        if hold { spareFailedSinceMovedOn = true }
        if hostId == starting { stopStarting() }
        dropSpare()
        quietWork.cancel()
        lookAgainAt = nil
    }

    func comingForward(_ hostId: Int) {
        if hostId != state.currentHostId { waitingForSettleSince = nil }
    }

    /// The person tapped or went back, so what failed out of sight may be tried again.
    func personMovedOn() {
        spareFailedSinceMovedOn = false
        letSpareGoForAnotherSite = false
        pages.preloads.tryFailedAgain()
    }

    func onPageSettled(_ hostId: Int, settled: Bool) {
        stoppedWaitingFor.remove(hostId)
        if settled { settledPages.insert(hostId) } else { settledPages.remove(hostId) }
        if settled, hostId == state.currentHostId { whenQuiet() }
    }

    func onLanded(_ hostId: Int) {
        if hostId == state.warmHostId { spareLanded = true }
        if hostId == starting { landed() }
    }

    /// `paths` is whitespace-separated, and only the app's own pages are kept.
    func onPreloadsListed(_ hostId: Int, paths: String) {
        guard hostId == state.currentHostId,
              let base = state.urlOf(hostId).flatMap(URL.init(string:)) ?? pages.navigators.webView(for: hostId)?.url else { return }
        let urls = paths.split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter(PagePoolSettings.isInScope)
            .compactMap { URL(string: $0, relativeTo: base)?.absoluteURL.absoluteString }
            .filter(isAppUrl)
        pages.preloads.set(urls)
        whenQuiet()
    }

    // Parity deviation: Android asks the system how much memory is free
    // before loading anything out of sight. iOS has no such reading for the web
    // views' own processes, so it waits a while after a memory warning instead.
    func memoryWarned() {
        memoryWarnedAt = pages.now()
    }

    private var memoryRestLeft: TimeInterval? {
        guard let warnedAt = memoryWarnedAt else { return nil }
        let left = memoryRest - (pages.now() - warnedAt)
        return left > 0 ? left : nil
    }

    func dropSpare() {
        guard let hostId = state.dropWarm() else { return }
        PagePoolEvents.record("spare let go", ("page", pages.navigatorName(hostId)))
        pages.removePage(hostId)
    }

    // MARK: - Private

    private func schedule(after delay: TimeInterval) {
        lookAgainAt = nil
        quietWork.start(after: delay) { [weak self] in self?.doQuietWork() }
    }

    /// A later look never pushes back one that's already due sooner.
    private func lookAgain(after delay: TimeInterval) {
        let at = pages.now() + delay
        if let due = lookAgainAt, due <= at { return }
        schedule(after: delay)
        lookAgainAt = at
    }

    private func doQuietWork() {
        lookAgainAt = nil
        guard starting == nil, !held, pages.markers.enabled, state.loadingHostId == nil, !inBackground else { return }
        if let rest = memoryRestLeft { return lookAgain(after: rest) }
        guard pageOnScreenSettled() else { return }
        guard let started = warmSpare() ?? preloadNext() else { return }
        starting = started
        pages.arrange()
        giveUpLater()
    }

    private func giveUpLater() {
        giveUpWork.start(after: giveUpAfter) { [weak self] in self?.gaveUp() }
    }

    /// Out of the window a spare may never land, and it would hold the spare's
    /// place for good, so one that hasn't landed goes as if it had failed. A page loading ahead goes too, to be
    /// tried again later, so a tap on its tab loads it behind the spinner rather than showing it half loaded.
    private func gaveUp() {
        guard let hostId = starting else { return }
        PagePoolEvents.fallback("gave up on a page starting out of sight", ("page", pages.navigatorName(hostId)))
        if hostId == state.warmHostId, !spareLanded {
            letSpareGo(hostId, hold: true)
        } else if state.isUnseen(hostId) {
            tryAheadAgainLater(hostId)
            pages.discard(hostId)
        }
        landed()
    }

    private func stopStarting() {
        giveUpWork.cancel()
        starting = nil
    }

    /// A page that never says it has finished, such as one without page-pool.js, is only waited on for `settleWaitLimit`.
    private func pageOnScreenSettled() -> Bool {
        if !options().waitsForSettledPage || settledPages.contains(state.currentHostId) {
            waitingForSettleSince = nil
            return true
        }
        let started = waitingForSettleSince ?? pages.now()
        waitingForSettleSince = started
        let waited = pages.now() - started
        if waited >= settleWaitLimit {
            if stoppedWaitingFor.insert(state.currentHostId).inserted {
                PagePoolEvents.fallback("page on screen never said it finished loading", ("page", pages.navigatorName(state.currentHostId)))
            }
            return true
        }
        lookAgain(after: settleWaitLimit - waited)
        return false
    }

    private func landed() {
        stopStarting()
        pages.arrange()
        whenQuiet()
    }

    private func warmSpare() -> Int? {
        if spareFailedSinceMovedOn { return nil }
        guard options().keepsSpare, let url = spareAddress(), let hostId = state.warmSpare(url.absoluteString) else { return nil }
        spareLanded = false
        PagePoolEvents.record("spare started", ("page", pages.navigatorName(hostId)))
        pages.createPage(hostId, at: url)
        return hostId
    }

    private func preloadNext() -> Int? {
        let next = pages.preloads.next { [state] in state.holds(state.currentHostId, $0) || state.hiddenHostAt($0) != nil }
        guard let address = next, spareOnTheSameSite(as: address), let hostId = state.preload(address) else { return nil }
        pages.preloads.loading(address)
        PagePoolEvents.record("page preloaded", ("page", pages.navigatorName(hostId)), ("url", address))
        visitAhead(hostId, address)
        // A visit that couldn't start has already let the page go and asked for the next.
        return state.isLive(hostId) ? hostId : nil
    }

    /// The spare must be on the page on screen's site, because a Turbo visit
    /// can't cross sites (such as app.example.com to other.example.com).
    private func spareAddress() -> URL? {
        guard let spare = spareURL() else { return nil }
        let onScreen = state.urlOf(state.currentHostId) ?? pages.navigators.webView(for: state.currentHostId)?.url?.absoluteString
        guard let onScreen, isAppUrl(onScreen), var site = URLComponents(string: onScreen) else { return spare }
        site.percentEncodedPath = URLComponents(url: spare, resolvingAgainstBaseURL: true)?.percentEncodedPath ?? spare.path
        site.query = nil
        site.fragment = nil
        return site.url ?? spare
    }

    private func spareOnTheSameSite(as address: String) -> Bool {
        guard let spare = state.warmHostId, let spareAt = pages.navigators.webView(for: spare)?.url,
              let url = URL(string: address) else { return true }
        if sameSite(spareAt, url) { return true }
        PagePoolEvents.fallback("spare on another site, let go", ("spare", spareAt.absoluteString), ("url", address))
        // Only one replacement starts until the person moves on, so a spare that keeps landing elsewhere isn't restarted forever.
        letSpareGo(spare, hold: letSpareGoForAnotherSite)
        if !letSpareGoForAnotherSite { whenQuiet() }
        letSpareGoForAnotherSite = true
        return false
    }
}

// MARK: - Pages loaded ahead

extension OutOfSight {
    /// The visit's requests say they're loaded ahead, so the site leaves notices and a chat widget alone. A page that can't be
    /// visited this way is let go, because a full load couldn't say it was loaded ahead.
    private func visitAhead(_ hostId: Int, _ address: String) {
        guard let url = URL(string: address) else { return }
        let cantVisit = guarded { [weak self] in self?.cantVisitAhead(hostId, url) }
        guard sameSite(pages.navigators.webView(for: hostId)?.url, url) else { return cantVisit() }
        pages.navigators.visit(hostId, url, natively: false, outOfSight: true, cantVisitAhead: cantVisit, started: {})
    }

    /// A tab tapped while its visit was being asked for is no longer loaded ahead, so it loads in full rather than wait out the spinner.
    private func cantVisitAhead(_ hostId: Int, _ url: URL) {
        // A tap may have taken the navigator for another page while this one's answer was on its way.
        guard let listed = state.pageIn(hostId)?.loadedAheadFor, samePage(listed, url.absoluteString) else { return }
        guard hostId == state.loadingHostId else {
            return aheadFailed(hostId, reason: "page loaded ahead couldn't be visited, let go")
        }
        let tapped = state.loadingURL.flatMap(URL.init(string:)) ?? url
        PagePoolEvents.record("tapped page loaded in full", ("page", pages.navigatorName(hostId)), ("url", tapped))
        pages.loadingFromScratch(hostId)
        pages.navigators.routeReplace(hostId, tapped)
        state.loadToken.map { state.onLoadStarted(hostId: hostId, token: $0) }
    }

    /// An unseen page is let go rather than show its error when the person gets there.
    func aheadFailed(_ hostId: Int, reason: String, url: String? = nil) {
        var details: [(String, Any?)] = [("page", pages.navigatorName(hostId))]
        if let url { details.append(("url", url)) }
        PagePoolEvents.fallback(reason, details: details)
        if state.isUnseen(hostId) {
            tryAheadAgainLater(hostId)
            pages.discard(hostId)
        }
        whenQuiet()
    }

    func letGoIfUnseen(_ hostId: Int) {
        guard state.isUnseen(hostId) else { return }
        pages.discard(hostId)
        whenQuiet()
    }

    // Parity deviation: Android stops loading ahead for the session when its renderer goes, as that one renderer
    // draws every page. Each iOS web view has its own process, so only the tab whose process ended goes, and the
    // other tabs load ahead again once memory has rested.
    /// iOS ends a hidden web view's process when memory runs short, so the tab goes as on a memory warning: it isn't
    /// loaded ahead again that session, and nothing starts out of sight for a while.
    func memoryTookBack(_ hostId: Int, reason: String) {
        PagePoolEvents.fallback(reason, ("page", pages.navigatorName(hostId)))
        memoryWarned()
        if state.isUnseen(hostId) { pages.discard(hostId) }
        whenQuiet()
    }

    private func tryAheadAgainLater(_ hostId: Int) {
        guard let page = state.pageIn(hostId), let url = page.loadedAheadFor ?? page.openedFor ?? page.url else { return }
        pages.preloads.failed(url)
    }
}
