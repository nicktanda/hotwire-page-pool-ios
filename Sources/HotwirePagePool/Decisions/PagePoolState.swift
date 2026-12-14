import Foundation

/// Decides which page goes in which navigator, and what back shows. It holds no views: the pool asks it what to do and does it.
///
/// Main's navigator belongs to the scene, so main is never dropped. A page loading behind the one on screen joins the back stack only once it is
/// shown. If the user does anything else first, the load is cancelled and the stack is put back, so the stack only ever holds pages the user has seen.
final class PagePoolState {
    let mainHostId: Int
    private let pageHostIds: [Int]

    private var pages: [LivePage]
    private let stack = BackStack()
    private let load = LoadInProgress()
    private var pending: LoadInProgress.Load? { load.current }

    /// The spare holds no page of its own, so nothing finds it, keeps it or goes back to it.
    private(set) var warmHostId: Int?

    private(set) var currentHostId: Int

    /// How many pages, including main, may be alive at once. Set from the device's memory.
    var capacity: Int

    /// When on, a tap never waits for a web view to start from scratch: without
    /// a ready spare it reuses a started web view instead.
    var growsThroughSpare = false

    /// Pages kept longer, such as the bottom bar's tabs, make way only once no other page can.
    var keptLonger: (Int) -> Bool = { _ in false }

    /// Told the address a page nobody has seen was opened for when a tap takes its navigator, so it may load ahead again.
    var onUnseenReused: (String) -> Void = { _ in }

    var isStarted: (Int) -> Bool = { _ in true }

    private var warmReady: Bool { warmHostId.map(isStarted) ?? false }

    var today: () -> DateComponents = { Calendar.current.dateComponents([.year, .month, .day], from: Date()) }

    init(mainHostId: Int, pageHostIds: [Int]) {
        self.mainHostId = mainHostId
        self.pageHostIds = pageHostIds
        pages = [LivePage(hostId: mainHostId, url: nil, lastShownAt: 0)]
        currentHostId = mainHostId
        capacity = 1 + pageHostIds.count
    }

    var livePages: [LivePage] { pages }

    var stackEntries: [StackEntry] { stack.all }

    var canGoBack: Bool { pending != nil || stack.count > 1 }

    /// The back stack without a page that is still loading, which is what is worth saving.
    var settledStackEntries: [StackEntry] { pending?.stackBefore ?? stack.all }

    var loadingHostId: Int? { pending?.hostId }

    var loadToken: Int? { pending?.token }

    var loadingURL: String? { pending?.url }

    /// Whether the page loading behind went into a navigator that held another page, which may still report.
    var loadReusesHost: Bool { pending?.previousURL != nil }

    /// Whether the page loading behind still shows another page it held before, so it mustn't come forward early. The
    /// spare only ever showed an empty page, so a load into it can come forward like one into a new web view.
    var loadShowsAnotherPage: Bool { pending.map { $0.previousURL != nil && !$0.intoSpare } ?? false }

    func isPreviousPageFailure(hostId: Int, url: String) -> Bool { load.isPreviousPageFailure(hostId, url: url) }

    func isStaleRender(hostId: Int, url: String) -> Bool { load.isStaleRender(hostId, url: url) }

    /// The spare's empty page can report late, after the spare was given to a page loaded ahead or a tap, or when a web view is rebuilt at it.
    func isSpareReport(_ hostId: Int, url: String) -> Bool { hostId != warmHostId && load.isSpare(hostId, url: url) }

    func onLoadStarted(hostId: Int, token: Int) { load.onStarted(hostId, token: token) }

    func urlOf(_ hostId: Int) -> String? { page(hostId)?.url }

    /// Whether the page in `hostId` is at `url`; see `LivePage.isAt`.
    func holds(_ hostId: Int, _ url: String) -> Bool { page(hostId)?.isAt(url, today: today()) ?? false }

    /// The navigator of a page out of sight that is at `url`, if there is one.
    func hiddenHostAt(_ url: String) -> Int? {
        pages.first { $0.hostId != currentHostId && $0.isAt(url, today: today()) }?.hostId
    }

    /// Puts the page on screen at the bottom of an empty back stack. A visit can
    /// arrive before that page has reported where it is, as a universal link
    /// does at launch, and back from the visit should still return to it.
    func startStack(with hostId: Int, url: String) {
        guard stack.isEmpty else { return }
        if let page = page(hostId), page.url == nil { page.url = url }
        stack.add(StackEntry(url: url, hostId: hostId))
    }

    /// What to do when the user goes to `url`. A page already alive elsewhere is
    /// shown. Otherwise the page loads into a new navigator while `canGrow`
    /// allows and there's room, or else reuses one: the page on screen's own
    /// navigator when `replaceCurrent` says it isn't to be kept, otherwise the
    /// first hidden page in the order they go (see `inOrderToGo`), skipping pages that `holdsTyping`. Nil when the page on screen is already at `url`.
    func navigate(
        to url: String,
        canGrow: Bool,
        replaceCurrent: Bool = false,
        holdsTyping: (Int) -> Bool = { _ in false }
    ) -> PoolAction? {
        if holds(currentHostId, url) { return nil }

        let stackBefore = stack.all
        let urlsBefore = urlsByHost()
        let action = action(for: url, canGrow: canGrow, replaceCurrent: replaceCurrent, holdsTyping: holdsTyping)
        stack.push(StackEntry(url: url, hostId: action.hostId))
        beginIfLoading(action, stackBefore: stackBefore, urlsBefore: urlsBefore)
        return action
    }

    /// What to do when the user goes back: cancel a page still loading behind, else go to the page before this one in the stack. Nil when there is nothing to go back to.
    func back(canGrow: Bool, replaceCurrent: Bool = false, holdsTyping: (Int) -> Bool = { _ in false }) -> PoolAction? {
        if let abandoned = cancelPending() { return .cancel(hostId: abandoned) }
        guard stack.count > 1 else { return nil }

        let stackBefore = stack.all
        let urlsBefore = urlsByHost()
        let previous = stack.pop()
        let action = action(for: previous.url, canGrow: canGrow, replaceCurrent: replaceCurrent, holdsTyping: holdsTyping)
        stack.setTopHost(action.hostId)
        beginIfLoading(action, stackBefore: stackBefore, urlsBefore: urlsBefore)
        return action
    }

    func warmSpare(_ url: String) -> Int? {
        guard warmHostId == nil, pending == nil, pages.count < capacity, let free = freeHostId() else { return nil }
        warmHostId = free
        // Remembering the empty page lets its late reports be told apart from the page that next loads in this navigator.
        load.spare(in: free, at: url)
        return free
    }

    /// A page is only preloaded while there's room for the next spare too, since every new page needs one.
    func preload(_ url: String) -> Int? {
        guard let warm = warmHostId, isStarted(warm), pending == nil, pages.count + 2 <= capacity,
              !pages.contains(where: { $0.isAt(url, today: today()) }) else { return nil }
        warmHostId = nil
        let page = opened(warm, for: url)
        page.loadedAheadFor = url
        pages.append(page)
        return warm
    }

    /// The page loading ahead becomes the page loading behind, as if the tap had started it. `goingBack` is for back to that page, which leaves the page on screen rather than add one.
    func takeOverLoadAhead(_ hostId: Int, url: String, goingBack: Bool = false) {
        let stackBefore = stack.all
        if goingBack { _ = stack.pop() } else { stack.push(StackEntry(url: url, hostId: hostId)) }
        stack.setTopHost(hostId)
        // Its navigator only showed the spare's empty page, whose late reports are still told apart, so it comes forward on time.
        load.begin(hostId, url: url, stackBefore: stackBefore, heldBefore: nil, isNew: false, intoSpare: true)
    }

    @discardableResult
    func dropWarm() -> Int? {
        guard let warm = warmHostId else { return nil }
        warmHostId = nil
        load.forget(warm)
        return warm
    }

    /// Cancels the page loading behind, putting the back stack as it was, and
    /// returns its navigator. Nil when nothing was loading.
    @discardableResult
    func cancelPending() -> Int? {
        guard let abandoned = load.end() else { return nil }
        stack.replace(with: abandoned.stackBefore)
        if page(abandoned.hostId)?.url == nil { load.leftBehind(in: abandoned.hostId, at: abandoned.url) }
        forgetAddress(of: abandoned.hostId)
        return abandoned.hostId
    }

    /// The page in `hostId` has come on screen at `now`.
    func onShown(_ hostId: Int, at now: TimeInterval) {
        if pending?.hostId == hostId {
            load.end()
            // Where it finally landed may be the page below, as when a link sends the user back where they came from.
            stack.dropRepeatBelowTop()
        }
        currentHostId = hostId
        page(hostId)?.lastShownAt = now
    }

    /// The page in `hostId` has reached `url`, after a load, a redirect or a
    /// visit within the page. While a page is loading behind, or until it first
    /// reports where it is, or while it was loaded ahead and hasn't been seen,
    /// `url` is where it landed. Anywhere it goes after
    /// that means the user has moved on, so it no longer answers to the address
    /// it was opened for. The back stack follows the page on screen.
    func onPageChanged(_ hostId: Int, url: String) {
        if isStaleRender(hostId: hostId, url: url) || isSpareReport(hostId, url: url) { return }
        guard let page = page(hostId) else { return }
        // A page not yet seen that stays under its own address, as a tab sends itself on to today, hasn't moved on.
        if hostId == pending?.hostId || page.landedOn == nil || (isUnseen(hostId) && isUnder(url, page.openedFor)) {
            page.landedOn = url
        } else if !samePage(url, page.openedFor), !samePage(url, page.landedOn) {
            page.openedFor = nil
            page.landedOn = nil
        }
        page.url = url

        let entry = StackEntry(url: url, hostId: hostId)
        let top = stack.top
        if hostId == pending?.hostId {
            if top?.hostId == hostId { stack.updateTop(entry) }
            return
        }
        guard hostId == currentHostId, pending == nil else { return }

        if top?.hostId == hostId {
            stack.replaceTop(entry)
        } else {
            stack.push(entry)
        }
    }

    /// The pages that can be dropped to free memory: those out of sight, apart from main, in the order they go.
    func droppable() -> [Int] {
        inOrderToGo(pages.filter { isOutOfSight($0.hostId) }).map(\.hostId)
    }

    /// Clears where the page in `hostId` is, as for main, which is never dropped, or a tab loading ahead whose web view a tap reuses.
    func forget(_ hostId: Int) {
        forgetAddress(of: hostId)
    }

    func isLive(_ hostId: Int) -> Bool { page(hostId) != nil }

    func pageIn(_ hostId: Int) -> LivePage? { page(hostId) }

    /// Gives a page restored after iOS closed the app back the address it was opened for, so its tab still finds it.
    func restoreOpening(_ hostId: Int, openedFor: String?, landedOn: String?, openedOn: DateComponents?) {
        guard let page = page(hostId) else { return }
        page.openedFor = openedFor
        page.landedOn = landedOn
        page.openedOn = openedOn
    }

    /// Lets the page in `hostId` go. Main and the page on screen are never dropped.
    func drop(_ hostId: Int) {
        guard hostId != mainHostId, hostId != currentHostId else { return }
        if hostId == warmHostId { warmHostId = nil }
        pages.removeAll { $0.hostId == hostId }
        load.forget(hostId)
    }

    /// The user signed out or switched account. Every other page shows the old
    /// session, so only the page on screen and main stay, with nothing to go
    /// back to. Returns the navigators to drop.
    @discardableResult
    func onSessionChanged() -> [Int] {
        cancelPending()
        // The spare page was loaded under the previous session too, so it goes as well.
        let toDrop = (pages.map(\.hostId) + [warmHostId].compactMap { $0 }).filter { $0 != mainHostId && $0 != currentHostId }
        toDrop.forEach(drop)
        if currentHostId != mainHostId { forgetAddress(of: mainHostId) }

        stack.keepTopOnly()
        return toDrop
    }

    /// Signing in: only main is left, with nothing to go back to.
    func reset() {
        load.clear()
        warmHostId = nil
        pages.removeAll { $0.hostId != mainHostId }
        page(mainHostId)?.forgetAddress()
        stack.clear()
        currentHostId = mainHostId
    }

    /// Puts back the pages and back stack saved before iOS closed the app, before any page has reported in.
    func restore(livePages: [LivePage], entries: [StackEntry], currentHostId: Int) {
        for live in livePages {
            pages.removeAll { $0.hostId == live.hostId }
            pages.append(live)
        }
        warmHostId = nil
        stack.replace(with: entries)
        self.currentHostId = currentHostId
    }

    // MARK: - Private

    private func page(_ hostId: Int) -> LivePage? {
        pages.first { $0.hostId == hostId }
    }

    private func opened(_ hostId: Int, for url: String) -> LivePage {
        let live = LivePage(hostId: hostId, url: url, lastShownAt: 0)
        live.openFor(url, today: today())
        return live
    }

    /// Clears where the page in `hostId` is, but remembers the address it was
    /// showing. The page still shows it until something new loads there, so a
    /// late report from it must not be taken for the new page.
    private func forgetAddress(of hostId: Int) {
        guard let page = page(hostId) else { return }
        if let url = page.url { load.leftBehind(in: hostId, at: url) }
        page.forgetAddress()
    }

    private func freeHostId() -> Int? {
        pageHostIds.first { id in id != warmHostId && !pages.contains { $0.hostId == id } }
    }

    private func urlsByHost() -> [Int: String?] {
        Dictionary(uniqueKeysWithValues: pages.map { ($0.hostId, $0.url) })
    }

    /// Records a load into another navigator as pending. Only a reused navigator can report the page it held before.
    private func beginIfLoading(_ action: PoolAction, stackBefore: [StackEntry], urlsBefore: [Int: String?]) {
        guard case let .load(hostId, url, create, warm) = action, hostId != currentHostId else { return }
        load.begin(hostId, url: url, stackBefore: stackBefore, heldBefore: urlsBefore[hostId] ?? nil, isNew: create, intoSpare: warm)
    }

    private func action(for url: String, canGrow: Bool, replaceCurrent: Bool, holdsTyping: (Int) -> Bool) -> PoolAction {
        if let live = pages.first(where: { $0.hostId != currentHostId && $0.isAt(url, today: today()) }) {
            return .show(hostId: live.hostId)
        }

        // A started spare takes the new page even when memory is short, since its web view already exists.
        if let warm = warmHostId, warmReady {
            warmHostId = nil
            pages.append(opened(warm, for: url))
            return .load(hostId: warm, url: url, create: false, warm: true)
        }

        let hidden = inOrderToGo(pages.filter { $0.hostId != currentHostId })
        // Through the spare, a new web view only starts from scratch when the page on screen and every hidden page hold typing.
        let startsFromScratch = !growsThroughSpare || (holdsTyping(currentHostId) && hidden.allSatisfy { holdsTyping($0.hostId) })
        // A spare still starting counts too, so the pool never runs one web view over its limit.
        if canGrow, startsFromScratch, pages.count + (warmHostId == nil ? 0 : 1) < capacity, let freeHostId = freeHostId() {
            pages.append(opened(freeHostId, for: url))
            return .load(hostId: freeHostId, url: url, create: true)
        }

        if replaceCurrent {
            page(currentHostId)?.openFor(url, today: today())
            return .load(hostId: currentHostId, url: url, create: false)
        }

        // Through the spare, the page on screen gives up its web view before a hidden page holding typing does.
        let onScreen = growsThroughSpare && !holdsTyping(currentHostId) ? currentHostId : nil
        let reused = hidden.first { !holdsTyping($0.hostId) }?.hostId ?? onScreen ?? hidden.first?.hostId ?? currentHostId
        if isUnseen(reused), let listed = page(reused).flatMap({ $0.loadedAheadFor ?? $0.openedFor }) { onUnseenReused(listed) }
        page(reused)?.openFor(url, today: today())
        return .load(hostId: reused, url: url, create: false)
    }

    /// A page back can't reach goes before one it can, so going back stays instant. Among the rest, a page kept longer, such as a tab, goes last.
    private func inOrderToGo(_ candidates: [LivePage]) -> [LivePage] {
        candidates.enumerated().sorted { lhs, rhs in
            let (left, right) = (wayGroup(lhs.element.hostId), wayGroup(rhs.element.hostId))
            if left != right { return left < right }
            if lhs.element.lastShownAt != rhs.element.lastShownAt { return lhs.element.lastShownAt < rhs.element.lastShownAt }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func wayGroup(_ hostId: Int) -> Int {
        if backReaches(hostId) { return 2 }
        return keptLonger(hostId) ? 1 : 0
    }

    /// The back stack has the address the user asked for, so a page that redirected elsewhere, as a tab does to today, still counts.
    private func backReaches(_ hostId: Int) -> Bool {
        guard let page = page(hostId) else { return false }
        let today = today()
        return stack.anyBelowTop(hostId) { page.isAt($0, today: today) }
    }
}

// MARK: - Which pages are in use

extension PagePoolState {
    /// Where back goes next. Nil while a page is loading behind, as back then cancels that load instead.
    var backTo: String? { pending == nil ? stack.all.dropLast().last?.url : nil }

    func isInUse(_ hostId: Int) -> Bool {
        hostId == currentHostId || hostId == pending?.hostId
    }

    func isOutOfSight(_ hostId: Int) -> Bool {
        hostId != mainHostId && !isInUse(hostId)
    }

    func isUnseen(_ hostId: Int) -> Bool {
        isOutOfSight(hostId) && page(hostId)?.lastShownAt == 0
    }
}
