import Foundation

/// Sees a page the user tapped through to the screen while it loads behind the
/// page on screen, with the spinner up meanwhile. The page comes forward once
/// its web view has drawn it, or after `timeout` if it never reports in. A page
/// loading into a web view that still shows another page is given
/// `stalledGiveUp` more, then is asked for natively.
final class LoadBehind {
    private let state: PagePoolState
    private let navigators: PageNavigators
    private let show: (Int, Bool) -> Void
    private let showLoading: () -> Void
    private let hideLoading: () -> Void
    private let guarded: Guarded

    var timeout = PagePoolRules.loadTimeout
    var stalledGiveUp = PagePoolRules.stalledLoadGiveUp

    var frames: FrameWaiter = DrawnFrames()

    /// Whether a load into a reused web view has passed its timeout. A second tap on the same link then asks for it again.
    private var stalled = false
    private var retried = Set<Int>()
    private var leaving: Int?
    private let timer: GuardedTimer
    private let giveUpTimer: GuardedTimer

    init(
        state: PagePoolState,
        navigators: PageNavigators,
        show: @escaping (Int, Bool) -> Void,
        showLoading: @escaping () -> Void,
        hideLoading: @escaping () -> Void,
        guarded: @escaping Guarded = { $0 }
    ) {
        self.state = state
        self.navigators = navigators
        self.show = show
        self.showLoading = showLoading
        self.hideLoading = hideLoading
        self.guarded = guarded
        timer = GuardedTimer(guarded: guarded)
        giveUpTimer = GuardedTimer(guarded: guarded)
    }

    func start() {
        stopTimers()
        stalled = false
        showLoading()
        startTimeout()
        guard leaving != state.currentHostId else { return }
        leaving = state.currentHostId
        navigators.webView(for: state.currentHostId)?.evaluateJavaScript(PageScripts.leaving(true), completionHandler: nil)
    }

    /// Whether `url` is already loading behind. A second tap on it leaves the load to finish, unless the load has stalled.
    func isLoading(_ url: String) -> Bool {
        guard let loading = state.loadingHostId else { return false }
        return !stalled && state.holds(loading, url)
    }

    /// The app came back with a page still loading behind, so it gets its whole
    /// timeout again rather than coming forward half drawn straight away. Going
    /// to the background told the page on screen it can be seen again, so it is
    /// told again that it is being left.
    func resume() {
        guard state.loadingHostId != nil else { return }
        stopTimers()
        startTimeout()
        if let leaving { navigators.webView(for: leaving)?.evaluateJavaScript(PageScripts.leaving(true), completionHandler: nil) }
    }

    private func startTimeout() {
        timer.start(after: timeout) { [weak self] in self?.onTimedOut() }
    }

    func stopTimers() {
        timer.cancel()
        giveUpTimer.cancel()
    }

    /// `cameForward` is true when the page that loaded is coming on screen, so the page it leaves isn't told it stays.
    func finish(cameForward: Bool = false) {
        stopTimers()
        stalled = false
        retried.removeAll()
        hideLoading()
        let stays = cameForward ? nil : leaving
        leaving = nil
        if let stays { navigators.webView(for: stays)?.evaluateJavaScript(PageScripts.leaving(false), completionHandler: nil) }
    }

    /// The page loading in `hostId` has loaded. A reused web view can report the
    /// page it held before just after the new visit begins, so its page's Turbo
    /// is asked first whether the visit has settled.
    func onLoaded(_ hostId: Int) {
        guard let webView = navigators.webView(for: hostId) else { return comeForward(hostId) }
        guard state.loadReusesHost, let token = state.loadToken else { return comeForward(hostId) }
        webView.evaluateJavaScript(PageScripts.visitSettled) { [weak self] settled, _ in
            self?.guarded { [weak self] in
                guard let self, settled as? Bool == true, self.state.loadingHostId == hostId, self.state.loadToken == token else { return }
                self.comeForward(hostId)
            }()
        }
    }

    /// `landed` is false when the page comes forward at a timeout, before its page has arrived.
    private func comeForward(_ hostId: Int, landed: Bool = true) {
        let token = state.loadToken
        guard let webView = navigators.webView(for: hostId) else { return show(hostId, landed) }
        frames.whenReady(webView, guarded { [weak self] in
            guard let self, self.state.loadingHostId == hostId, self.state.loadToken == token else { return }
            self.show(hostId, landed)
        })
    }

    // Parity deviation: Hotwire on Android shows its error for a failed
    // visit made inside the page, but Hotwire on iOS shows nothing, so iOS asks
    // for the page again natively, once, for those failures too.
    /// A visit in `hostId` failed at `url`. Returns true when the failure is the
    /// loading page's own, so it comes forward with its error. A failure of the
    /// page the web view held before, or of a visit made inside the page, which
    /// shows nothing, has the page asked for again natively instead, once, so
    /// Hotwire shows its error.
    func onFailed(_ hostId: Int, url: String, inPage: Bool) -> Bool {
        guard !state.isStaleRender(hostId: hostId, url: url), hostId == state.loadingHostId else { return false }
        return !((inPage || state.isPreviousPageFailure(hostId: hostId, url: url)) && retry(hostId))
    }

    private func retry(_ hostId: Int) -> Bool {
        guard let token = state.loadToken, let address = state.loadingURL, let url = URL(string: address),
              retried.insert(token).inserted else { return false }
        PagePoolEvents.record("load retried", ("page", navigators.navigatorName(hostId)), ("url", address))
        navigators.routeReplace(hostId, url)
        return true
    }

    /// The page loading behind hasn't reported in within `timeout`. A new web
    /// view, or the spare, comes forward anyway. A reused one still shows its
    /// old page until the new one draws, so it waits longer instead.
    private func onTimedOut() {
        guard let loading = state.loadingHostId else { return }
        PagePoolEvents.fallback("load timed out", ("page", navigators.navigatorName(loading)), ("showsAnotherPage", state.loadShowsAnotherPage))
        guard state.loadShowsAnotherPage else { return comeForward(loading, landed: false) }
        stalled = true
        giveUpTimer.start(after: stalledGiveUp) { [weak self] in self?.onGaveUp() }
    }

    /// A load into a reused web view still hasn't drawn, so it is asked for
    /// natively, which takes the old page away and shows Hotwire's loading
    /// view, then the page or its error.
    private func onGaveUp() {
        guard stalled, let loading = state.loadingHostId, let address = state.loadingURL, let url = URL(string: address) else { return }
        PagePoolEvents.fallback("stalled load asked for natively", ("page", navigators.navigatorName(loading)), ("url", address))
        navigators.routeReplace(loading, url, reset: true)
        DispatchQueue.main.async(execute: guarded { [weak self] in
            if self?.state.loadingHostId == loading { self?.comeForward(loading, landed: false) }
        })
    }
}
