import HotwireNative
import UIKit

/// Holds the pool's pages on screen. An app with its own chrome, such as a native tab bar, can subclass it and lay
/// out `contentView`, and override the `PagePoolHost` methods to follow the page on screen.
@MainActor
open class PagePoolViewController: UIViewController {
    public let contentView = UIView()

    private(set) lazy var pageContainers = PageContainers(parent: self, contentView: contentView)
    private(set) weak var pool: PagePool?
    private var main: Navigator?
    private let spinner = LoadingSpinner()

    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(main: Navigator, pool: PagePool) {
        self.main = main
        self.pool = pool
    }

    override open var childForStatusBarStyle: UIViewController? { pageContainers.current ?? children.first }

    override open var childForStatusBarHidden: UIViewController? { pageContainers.current ?? children.first }

    override open func viewDidLoad() {
        super.viewDidLoad()
        layOutContentView()
        guard let main else { return }
        pageContainers.add(main.rootViewController)
        pageContainers.show(current: pageContainers.current ?? main.rootViewController, loading: pageContainers.loading, starting: pageContainers.starting)
    }

    /// Fills the screen with the pages. Override to make room for other views.
    open func layOutContentView() {
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: view.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    open func pageShown(source: String, at url: URL?) {}

    open func pageDropped(source: String) {}

    open func pagesReset() {}

    open func pageFailed(source: String) {}

    open func showLoading() {
        guard isViewLoaded else { return }
        spinner.show(over: contentView, in: view)
    }

    open func hideLoading() {
        spinner.hide()
    }
}

extension PagePoolViewController: @preconcurrency PagePoolHost {}

/// The spinner over the page on screen while another loads behind it. It only appears once a load has taken a
/// moment, and stays a moment once shown, so it doesn't flicker.
final class LoadingSpinner {
    private let indicator = UIActivityIndicatorView(style: .large)
    private var revealWork: DispatchWorkItem?
    private var shownAt: Date?

    func show(over contentView: UIView, in view: UIView) {
        revealWork?.cancel()
        let work = DispatchWorkItem { [weak self, weak view, weak contentView] in
            guard let self, let view, let contentView else { return }
            self.indicator.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(self.indicator)
            NSLayoutConstraint.activate([
                self.indicator.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                self.indicator.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
            ])
            self.indicator.startAnimating()
            self.shownAt = Date()
        }
        revealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PagePoolRules.spinnerRevealDelay, execute: work)
    }

    func hide() {
        revealWork?.cancel()
        revealWork = nil
        guard let shownAt else { return }
        let left = PagePoolRules.spinnerMinimumVisible - Date().timeIntervalSince(shownAt)
        self.shownAt = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, left)) { [indicator] in
            indicator.stopAnimating()
            indicator.removeFromSuperview()
        }
    }
}
