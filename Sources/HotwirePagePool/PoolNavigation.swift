import HotwireNative
import UIKit

/// Carries out what `PagePoolState` decides for taps and back, and sees a page loading behind the one on screen through to coming forward.
final class PoolNavigation {
    private let pages: PoolPages
    private let loadBehind: LoadBehind
    private let outOfSight: OutOfSight
    private let webViewEnds: WebViewEnds
    private let guarded: Guarded
    private let pictureRelease: GuardedTimer

    private var state: PagePoolState { pages.state }
    private var navigators: PageNavigators { pages.navigators }

    /// The page pushed off screen by a load that came forward, and when, so a tap made on it just before still counts.
    private var replacedByLoad: (hostId: Int, at: TimeInterval)?

    var nextVisitFresh = false

    /// A tab tapped while still loading ahead, with the address it loads ahead at and whether its page has arrived.
    private struct TakenOver { let hostId: Int; let url: String; var landed = false }

    private var takenOver: TakenOver?

    /// Counts visits and backs, so the app coming back can tell whether the person has moved on.
    private(set) var navigations = 0

    /// Lets a reveal that has since been superseded do nothing.
    private var reveals = 0

    /// Lets a page that has drawn take away only its own picture, not a newer one.
    private var heldPictures = 0

    // Parity deviation: Hotwire's error screen on iOS stays over the page until a native visit, so a kept page showing it is asked for again natively when it comes back. Android's error screen goes with any visit.
    private(set) var showingError = Set<Int>()

    init(
        pages: PoolPages,
        loadBehind: LoadBehind,
        outOfSight: OutOfSight,
        webViewEnds: WebViewEnds,
        guarded: @escaping Guarded
    ) {
        self.pages = pages
        self.loadBehind = loadBehind
        self.outOfSight = outOfSight
        self.webViewEnds = webViewEnds
        self.guarded = guarded
        pictureRelease = GuardedTimer(guarded: guarded)
        pages.onForget { [unowned self] hostId in
            if hostId == self.takenOver?.hostId { self.takenOver = nil }
            self.showingError.remove(hostId)
        }
    }

    var hasPendingLoad: Bool { state.loadingHostId != nil }

    func navigate(_ url: URL) {
        navigations += 1
        let address = url.absoluteString
        outOfSight.personMovedOn()
        replacedByLoad = nil
        let fresh = nextVisitFresh
        nextVisitFresh = false
        if loadBehind.isLoading(address) { return }
        if state.holds(state.currentHostId, address) {
            // Cancelling the load can leave nothing to go back to.
            cancelLoad()
            if pages.unsent.has(state.currentHostId) {
                PagePoolEvents.record("not reloaded, holds typing", ("page", pages.navigatorName(state.currentHostId)))
            } else {
                visitInPlace(state.currentHostId, address)
            }
            return
        }

        // The abandoned load may give its web view to the new page, so it's only let go afterwards.
        let abandoned = abandonLoad(keepingUnseen: true)
        let ahead = outOfSight.loadingAheadAt(address)
        let forgotten = fresh ? ahead : nil
        defer { [abandoned, forgotten].compactMap { $0 }.forEach(outOfSight.letGoIfUnseen) }
        pages.startStack()
        if !fresh, let ahead { return takeOverLoadAhead(ahead, address) }
        if let forgotten {
            // The tab loading ahead may not show what the form changed, but its web view is kept for this tap to load in.
            outOfSight.handOver(forgotten)
            state.forget(forgotten)
        } else if fresh, let hidden = state.hiddenHostAt(address), !pages.unsent.has(hidden) {
            pages.discard(hidden)
        }
        guard let action = state.navigate(to: address, canGrow: true, replaceCurrent: givesUpItsNavigator(), holdsTyping: pages.unsent.has) else { return }
        perform(action)
    }

    @discardableResult
    func back() -> Bool {
        navigations += 1
        outOfSight.personMovedOn()
        nextVisitFresh = false
        replacedByLoad = nil
        if takesOverLoadAheadOnBack() { return true }
        guard let action = state.back(canGrow: true, replaceCurrent: givesUpItsNavigator(), holdsTyping: pages.unsent.has) else {
            return false
        }
        perform(action)
        return true
    }

    // Parity deviation: Android hands a back with nothing behind to the
    // page's own history, which it clears as the pool reuses a WebView.
    /// With nothing behind, back does nothing, because iOS can't clear a web
    /// view's history and anything older belongs to a page it held before.
    func backFrom(_ name: String) {
        if hasPendingLoad {
            cancelLoad()
        } else if !back() {
            PagePoolEvents.record("back with nothing behind", ("page", name))
        }
    }

    func cancelLoad() {
        abandonLoad()
    }

    // MARK: - What pages and Hotwire report

    func onLoaded(_ hostId: Int, url: String) {
        if state.isSpareReport(hostId, url: url) {
            // A web view rebuilt where its navigator started, the spare's page, still goes back to the page it held.
            if let address = pages.recovery.takeAddress(of: hostId) { visitInPlace(hostId, address) }
            return
        }
        outOfSight.onLanded(hostId)
        if hostId == state.currentHostId { releasePictureOnceDrawn(hostId) }
        pages.refreshes.end(hostId)
        // A restarted web view can land on the page it held before, so it's sent on to where it was.
        if let address = webViewEnds.takeReturn(of: hostId, landedAt: url) {
            visitInPlace(hostId, address)
            return
        }
        guard !state.isStaleRender(hostId: hostId, url: url) else { return }
        showingError.remove(hostId)
        state.onPageChanged(hostId, url: url)
        dropOlderCopy(of: hostId, at: url)
        if hostId == takenOver?.hostId {
            takenOver?.landed = true
            if hostId == state.currentHostId {
                takenOver = nil
                tellShown(hostId, firstShow: true)
            }
        }
        if hostId == state.loadingHostId { loadBehind.onLoaded(hostId) }
    }

    /// It may refresh itself now, so nothing starts out of sight until it says it has finished again.
    private func tellShown(_ hostId: Int, firstShow: Bool) {
        outOfSight.onPageSettled(hostId, settled: false)
        navigators.webView(for: hostId)?.evaluateJavaScript(PageScripts.shown(firstShow: firstShow), completionHandler: nil)
    }

    func onLoadFailed(_ hostId: Int, name: String, url: String, inPage: Bool) {
        if hostId == state.warmHostId { return outOfSight.spareFailed(hostId) }
        if state.isSpareReport(hostId, url: url) { return }
        outOfSight.onLanded(hostId)
        if state.isUnseen(hostId) { return outOfSight.aheadFailed(hostId, reason: "page loaded out of sight failed", url: url) }
        guard loadBehind.onFailed(hostId, url: url, inPage: inPage) else { return }
        show(hostId)
        pages.host?.pageFailed(source: name)
    }

    func onErrorShown(_ hostId: Int) {
        guard state.isLive(hostId) else { return }
        showingError.insert(hostId)
        if hostId == state.currentHostId { pages.containers?.releasePicture() }
    }

    // MARK: - Carrying out a decision

    private func givesUpItsNavigator() -> Bool {
        !pages.markers.isKept(state.currentHostId) && !pages.unsent.has(state.currentHostId)
    }

    private func perform(_ action: PoolAction) {
        PagePoolEvents.record(action, page: pages.navigatorName(action.hostId), shownAt: state.urlOf(action.hostId))
        switch action {
        case .show(let hostId): show(hostId, refresh: true)
        case let .load(hostId, url, create, _): load(hostId, url, create: create)
        case .cancel(let hostId): hideAbandoned(hostId)
        }
    }

    private func load(_ hostId: Int, _ address: String, create: Bool) {
        guard let url = URL(string: address) else { return }
        if hostId == state.currentHostId {
            visitInPlace(hostId, address)
            return
        }

        loadBehind.start()
        pages.forgetPage(hostId)
        pages.host?.pageDropped(source: pages.navigatorName(hostId))

        if create {
            pages.createPage(hostId, at: url)
        } else {
            visitInPlace(hostId, address)
        }
        pages.arrange()
    }

    /// `refresh` is for a page that was already alive and may be out of date. `landedBehind` is for a page that
    /// loaded behind, which is told too, so it lists the pages to load ahead now it's on screen.
    func show(_ hostId: Int, refresh: Bool = false, landedBehind: Bool = false) {
        // A page loaded ahead was fetched without what the site only gives the page on screen, so it fetches itself again.
        let shownForTheFirstTime = hostId == takenOver?.hostId
        let firstShow = state.isUnseen(hostId) || shownForTheFirstTime
        outOfSight.comingForward(hostId)
        loadBehind.finish(cameForward: true)
        pages.containers?.releasePicture()
        let leaving = state.currentHostId
        replacedByLoad = hostId == state.loadingHostId && leaving != hostId ? (leaving, pages.now()) : nil
        state.onShown(hostId, at: pages.now())
        if let address = state.urlOf(hostId) { dropOlderCopy(of: hostId, at: address) }
        // A page not to be kept goes only once it's no longer covering the page coming forward.
        let lettingGo = leaving != hostId && !pages.markers.isKept(leaving)
        let leftAt = state.urlOf(leaving)
        let covered = bringForward(hostId, from: leaving) { [weak self] in
            if lettingGo { self?.letGoIfStillLeft(leaving, at: leftAt) }
        }

        let webView = navigators.webView(for: hostId)
        pages.host?.pageShown(source: pages.navigatorName(hostId), at: webView?.url)
        if refresh, showingError.contains(hostId), let address = state.urlOf(hostId) {
            visitInPlace(hostId, address)
        } else if refresh || (shownForTheFirstTime && takenOver?.landed == true) {
            tellShown(hostId, firstShow: firstShow)
        } else if landedBehind, !shownForTheFirstTime {
            // It has only just loaded, so it isn't counted as loading again.
            webView?.evaluateJavaScript(PageScripts.shown(firstShow: false), completionHandler: nil)
        }
        // A tab that came forward at the timeout, before its page arrived, is told once it lands, as its web view still holds the spare.
        if shownForTheFirstTime, takenOver?.landed == true { takenOver = nil }
        if lettingGo, !covered { pages.letGoUnlessTyping(leaving) }
        outOfSight.whenQuiet()
    }

    private func letGoIfStillLeft(_ hostId: Int, at address: String?) {
        guard !state.isInUse(hostId), state.isLive(hostId),
              samePage(state.urlOf(hostId), address), !pages.markers.isKept(hostId) else { return }
        pages.letGoUnlessTyping(hostId)
    }

    /// A page on the app's other site, such as other.example.com from app.example.com, can't be visited by the page's Turbo, so it is loaded from scratch through Hotwire instead.
    func visitInPlace(_ hostId: Int, _ address: String) {
        guard let url = URL(string: address) else { return }
        pages.refreshOver(hostId)
        webViewEnds.forgetReturn(of: hostId)
        let token = hostId == state.loadingHostId ? state.loadToken : nil
        // Hotwire's error screen only goes with a native visit.
        let natively = showingError.remove(hostId) != nil
        let routingNatively = guarded { [weak self] in
            guard let self else { return }
            // A new document replaces the one that said it had finished loading.
            self.pages.loadingFromScratch(hostId)
            guard hostId == self.state.currentHostId else { return }
            self.holdPictureUntilLoaded()
        }
        let started = guarded { [weak self] in
            if let token { self?.state.onLoadStarted(hostId: hostId, token: token) }
        }
        if !sameSite(navigators.webView(for: hostId)?.url, url) {
            PagePoolEvents.record("visit to another site loaded from scratch", ("page", pages.navigatorName(hostId)), ("url", address))
            routingNatively()
            return navigators.routeReplace(hostId, url, reset: true, started: started)
        }
        navigators.visit(hostId, url, natively: natively, outOfSight: hostId != state.currentHostId, routingNatively: routingNatively, started: started)
    }

    /// Hotwire gives a page it loads natively a new, empty screen, so a picture of the old page stays over it until the page loads, fails or times out.
    private func holdPictureUntilLoaded() {
        pages.containers?.holdPicture()
        heldPictures += 1
        pictureRelease.start(after: loadBehind.timeout) { [weak self] in self?.pages.containers?.releasePicture() }
    }

    private func releasePictureOnceDrawn(_ hostId: Int) {
        guard pages.containers?.isHoldingPicture == true, let webView = navigators.webView(for: hostId) else { return }
        let held = heldPictures
        loadBehind.frames.whenReady(webView, guarded { [weak self] in
            guard let self, self.heldPictures == held, hostId == self.state.currentHostId else { return }
            self.pages.containers?.releasePicture()
        })
    }

    /// A kept page that left the window has to draw again, which flashes an empty page, so it goes in behind the leaving page until it has drawn. Returns true when the leaving page stays as that cover.
    @discardableResult
    private func bringForward(_ hostId: Int, from leaving: Int, uncovered: @escaping () -> Void = {}) -> Bool {
        guard leaving != hostId, let coming = pages.navigator(for: hostId)?.rootViewController,
              pages.containers?.isInWindow(coming) == false, let webView = navigators.webView(for: hostId) else {
            pages.arrange()
            return false
        }
        pages.arrange(cover: pages.navigator(for: leaving)?.rootViewController)
        reveals += 1
        let reveal = reveals
        loadBehind.frames.whenReady(webView, guarded { [weak self] in
            guard let self else { return }
            if self.reveals == reveal { self.pages.containers?.uncover() }
            uncovered()
        })
        return true
    }

    /// The page on screen can land where a kept page already is, as when a
    /// form sends the user back to the list it came from. The older copy would otherwise be found first.
    private func dropOlderCopy(of hostId: Int, at url: String) {
        guard hostId == state.currentHostId, let older = state.hiddenHostAt(url), older != state.loadingHostId else { return }
        pages.letGoUnlessTyping(older)
    }
}

// MARK: - A tap on a page that just left the screen, and a load given up on

extension PoolNavigation {
    func leftScreenForALoad(_ hostId: Int) -> Bool {
        justLeft()?.hostId == hostId
    }

    func justLeft() -> (hostId: Int, until: TimeInterval)? {
        guard let replacedByLoad else { return nil }
        let until = replacedByLoad.at + PagePoolRules.lateTapWindow
        return pages.now() <= until ? (replacedByLoad.hostId, until) : nil
    }

    func forgetTaps() {
        nextVisitFresh = false
        replacedByLoad = nil
    }

    /// `keepingUnseen` leaves a page nobody has seen for the caller to deal with.
    @discardableResult
    private func abandonLoad(keepingUnseen: Bool = false) -> Int? {
        guard let hostId = state.cancelPending() else { return nil }
        hideAbandoned(hostId, keepingUnseen: keepingUnseen)
        return hostId
    }

    /// A page nobody has seen no longer knows its address once its load is
    /// given up on, so nothing could find it again and it goes.
    private func hideAbandoned(_ hostId: Int, keepingUnseen: Bool = false) {
        let wasLoadingAhead = takenOver.flatMap { $0.hostId == hostId ? $0.url : nil }
        // A tab taken over that already came forward is still told once it lands, whatever else is given up on.
        if wasLoadingAhead != nil { takenOver = nil }
        loadBehind.finish()
        if let wasLoadingAhead {
            pages.preloads.loadAgain(wasLoadingAhead)
            // The next tap may load in its web view, so it's let go only after.
            if !keepingUnseen { pages.discard(hostId) }
        } else if !keepingUnseen {
            outOfSight.letGoIfUnseen(hostId)
        }
        pages.arrange()
        // A page already seen stays, so a spare is asked for here, as the next tap would otherwise reuse a kept page.
        outOfSight.whenQuiet()
    }
}

// MARK: - A tap on a page still loading ahead, and reloads Turbo asks for

extension PoolNavigation {
    /// A tab still loading ahead hasn't landed, so going back to it waits behind the page on screen, as a tap on it does.
    private func takesOverLoadAheadOnBack() -> Bool {
        guard let address = state.backTo, let ahead = outOfSight.loadingAheadAt(address) else { return false }
        takeOverLoadAhead(ahead, address, goingBack: true)
        return true
    }

    private func takeOverLoadAhead(_ hostId: Int, _ address: String, goingBack: Bool = false) {
        PagePoolEvents.record(goingBack ? "back while loading ahead" : "tapped while loading ahead", ("page", pages.navigatorName(hostId)), ("url", address))
        outOfSight.handOver(hostId)
        let page = state.pageIn(hostId)
        takenOver = TakenOver(hostId: hostId, url: page?.loadedAheadFor ?? page?.openedFor ?? address)
        state.takeOverLoadAhead(hostId, url: address, goingBack: goingBack)
        loadBehind.start()
        navigators.webView(for: hostId)?.evaluateJavaScript(PageScripts.notLoadingAhead, completionHandler: nil)
        pages.arrange()
        // A page already seen stays, so a spare is asked for here, as the next tap would otherwise reuse a kept page.
        outOfSight.whenQuiet()
    }

    /// Turbo asks for a reload after a deploy. A page loaded ahead or the spare just goes, as a full load out of sight couldn't say it was loaded ahead.
    func onPageInvalidated(_ hostId: Int, url: String) {
        if hostId == state.warmHostId {
            PagePoolEvents.fallback("spare's scripts changed, let go", ("page", pages.navigatorName(hostId)))
            outOfSight.dropSpare()
            return outOfSight.whenQuiet()
        }
        if state.isUnseen(hostId) { return outOfSight.aheadFailed(hostId, reason: "page loaded ahead's scripts changed, let go") }
        pages.loadingFromScratch(hostId)
        let address = hostId == state.loadingHostId ? state.loadingURL ?? url : url
        PagePoolEvents.fallback("page's scripts changed, loaded again", ("page", pages.navigatorName(hostId)), ("url", address))
        URL(string: address).map { navigators.routeReplace(hostId, $0, reset: true) }
    }
}
