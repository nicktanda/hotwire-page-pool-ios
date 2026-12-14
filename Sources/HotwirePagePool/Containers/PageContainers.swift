import HotwireNative
import UIKit

/// Where live pages go on screen. Each page's navigation controller is a child
/// of `parent`: the page on screen sits in front, a page loading behind stays
/// in the window under it so it keeps drawing, and the rest leave the window,
/// which slows their timers and has them report themselves hidden.
final class PageContainers {
    private weak var parent: UIViewController?
    private let contentView: UIView

    private(set) var pages: [UIViewController] = []
    private(set) var current: UIViewController?
    private(set) var loading: UIViewController?

    /// A web view starting out of sight, such as the spare, which iOS only loads while it is in the window.
    private(set) var starting: UIViewController?

    /// The page left in front of `current` until `uncover()`, so a kept page
    /// coming back has drawn before it is seen.
    private(set) var cover: UIViewController?

    /// The page on screen went without another taking its place yet, so the next one shown is a change.
    private var currentRemoved = false

    /// A still picture of the page on screen, held over it while Hotwire loads
    /// that page's screen again.
    private var heldPicture: UIView?

    var finishedShowing: (UIViewController) -> Bool = { _ in true }

    /// Moves VoiceOver's focus to the new page rather than leaving it on one that has left.
    var announce: (UIView) -> Void = { UIAccessibility.post(notification: .screenChanged, argument: $0) }

    init(parent: UIViewController, contentView: UIView) {
        self.parent = parent
        self.contentView = contentView
    }

    func add(_ page: UIViewController) {
        guard let parent, !pages.contains(page) else { return }
        pages.append(page)
        parent.addChild(page)
        page.didMove(toParent: parent)
    }

    /// A cover removed early, as when memory runs low while a kept page draws,
    /// uncovers the page on screen so it takes taps and VoiceOver straight away.
    func remove(_ page: UIViewController) {
        pages.removeAll { $0 === page }
        if current === page {
            current = nil
            cover = nil
            currentRemoved = true
        }
        if loading === page { loading = nil }
        if starting === page { starting = nil }
        let wasCover = cover === page
        if wasCover { cover = nil }
        page.willMove(toParent: nil)
        if page.view.superview != nil { detach(page) }
        page.removeFromParent()
        if wasCover, let current, current.view.superview === contentView {
            settleWhoIsReachable()
            announce(current.view)
        }
    }

    /// Puts `current` in front and `loading` and `starting` behind it, and takes every other
    /// page out of the window. A page leaving is told it is being switched away
    /// from, as a tab would be; otherwise, when the user comes back to it,
    /// Hotwire would put back what it showed over whatever the pool has since
    /// loaded. A page Hotwire hasn't finished showing yet, such as main hidden
    /// by a restore at launch, leaves normally, so Hotwire finishes showing it
    /// when it comes back.
    ///
    /// `cover` is a page to leave in front of `current` for now. A kept page
    /// that left the window has to draw again, so it goes in behind the page it
    /// replaces until `uncover()`. A cover already in front stays while
    /// `current` is the same page, as a spare may land while the page draws.
    func show(current: UIViewController, loading: UIViewController?, starting: UIViewController? = nil, cover: UIViewController? = nil) {
        let changed = (self.current != nil || currentRemoved) && current !== self.current
        currentRemoved = false
        let starting = starting === loading || starting === current ? nil : starting
        let cover = cover ?? (changed ? nil : self.cover.flatMap { $0 === loading || $0 === starting || $0 === current ? nil : $0 })
        let uncovered = !changed && self.cover != nil && cover == nil
        self.current = current
        self.loading = loading
        self.starting = starting
        self.cover = cover
        guard let parent, parent.isViewLoaded else { return }
        defer { if changed || uncovered, cover == nil { announce(current.view) } }
        let onScreen = parent.view.window != nil
        for page in pages where page !== current && page !== loading && page !== starting && page !== cover && page.view.superview != nil {
            sendAway(page)
        }
        if let starting { attach(starting, appearing: onScreen) }
        if let loading { attach(loading, appearing: onScreen) }
        attach(current, appearing: onScreen)
        contentView.bringSubviewToFront(cover?.view ?? current.view)
        settleWhoIsReachable()
        if let heldPicture { contentView.bringSubviewToFront(heldPicture) }
        parent.setNeedsStatusBarAppearanceUpdate()
    }

    /// Whether `page` is in the window, so it is drawn and ready to show straight away.
    func isInWindow(_ page: UIViewController) -> Bool {
        page.view.superview === contentView
    }

    /// Takes away the page left in front by `show(current:loading:starting:cover:)`.
    func uncover() {
        guard let current else { return }
        guard let cover else { return settleWhoIsReachable() }
        self.cover = nil
        if cover !== current && cover !== loading && cover !== starting && cover.view.superview != nil { sendAway(cover) }
        contentView.bringSubviewToFront(current.view)
        if let heldPicture { contentView.bringSubviewToFront(heldPicture) }
        settleWhoIsReachable()
        announce(current.view)
    }

    /// Pages loading behind, starting out of sight, or covered are in the window
    /// too, so only the uncovered page on screen takes taps and VoiceOver.
    private func settleWhoIsReachable() {
        for page in pages where page.view.superview === contentView {
            let reachable = page === current && cover == nil
            page.view.isUserInteractionEnabled = reachable
            page.view.accessibilityElementsHidden = !reachable
        }
    }

    /// Holds a still picture of the page on screen over it, until `releasePicture()`.
    func holdPicture() {
        guard heldPicture == nil, let view = current?.view, view.superview === contentView,
              let picture = view.snapshotView(afterScreenUpdates: false) else { return }
        picture.frame = view.frame
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(picture)
        heldPicture = picture
    }

    var isHoldingPicture: Bool { heldPicture != nil }

    func releasePicture() {
        heldPicture?.removeFromSuperview()
        heldPicture = nil
    }

    /// Takes a page out of the window. A page Hotwire has finished showing is
    /// told it is being switched away from, as a tab would be.
    private func sendAway(_ page: UIViewController) {
        let top = (page as? UINavigationController)?.topViewController as? VisitableViewController
        if let top, finishedShowing(top) {
            top.disappearReason = .tabDeselected
        }
        detach(page)
    }

    /// Adds a page's view to the content view. `appearing` is true when the
    /// parent is already on screen: UIKit isn't transitioning the window then,
    /// so the page is told it is appearing here.
    private func attach(_ page: UIViewController, appearing: Bool) {
        guard page.view.superview !== contentView else { return }
        if appearing { page.beginAppearanceTransition(true, animated: false) }
        page.view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(page.view)

        NSLayoutConstraint.activate([
            page.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            page.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            page.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            page.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        if appearing { page.endAppearanceTransition() }
    }

    private func detach(_ page: UIViewController) {
        let appearing = parent?.view.window != nil
        if appearing { page.beginAppearanceTransition(false, animated: false) }
        page.view.removeFromSuperview()
        if appearing { page.endAppearanceTransition() }
    }
}
