import Foundation
import XCTest
import UIKit
import WebKit
import HotwireNative
@testable import HotwirePagePool

/// Waits for an outcome instead of sleeping for a guess.
///
/// The code under test hops to the main queue in places, so a test has to let
/// the run loop turn — but a fixed sleep is the wrong tool. It makes the test
/// slower than it needs to be on a fast machine, flakier than it should be on a
/// slow one, and when it goes wrong it fails on some later assertion that says
/// nothing about what was actually being waited for.
///
/// This returns the moment `condition` holds, and on timeout fails with the
/// caller's file and line and a description of what never happened.
///
///     assertEventually("the progress bar is removed") { bar.superview == nil }
func assertEventually(
    _ description: String,
    timeout: TimeInterval = 5,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    XCTFail("timed out after \(timeout)s waiting for \(description)", file: file, line: line)
}

/// Lets queued main-queue work run without asserting anything.
///
/// Only for the cases where the point is to give the code a real chance to act
/// and then confirm it did *not* — where there is no condition to wait for.
/// Everywhere else, prefer `assertEventually`.
func drainMainQueue(for seconds: TimeInterval = 0.2) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

/// Records the JavaScript the app hands to its web view.
///
/// Hotwire builds every Session's web view through `Hotwire.config.makeCustomWebView`,
/// a public hook it provides for exactly this, so the spy needs no production change.
/// Without it, every handler whose only output is `evaluateJavaScript` is untestable
/// and its test can assert nothing.
///
/// Intercepts `evaluateJavaScript(_:completionHandler:)`, which is what the app uses.
/// The `contentWorld` and `callAsyncJavaScript` variants are declared in a WKWebView
/// extension and so cannot be overridden; a move to one of those would leave this
/// recording nothing, which is why every class using the spy keeps a positive
/// assertion alongside its negative ones.
final class SpyWebView: PageWebView {
    private(set) var evaluated: [String] = []

    /// What every evaluation answers with, such as `true` for a page whose Turbo started a visit.
    var reply: Any?

    /// What the page answers when asked whether its visit has settled.
    var settled = true

    /// Every address the web view was asked to load, as a reload from scratch does.
    private(set) var loaded: [URL] = []

    /// The address the page has moved on to, for a test where it moved inside the page.
    var shownURL: URL?

    override var url: URL? { shownURL ?? super.url }

    override func load(_ request: URLRequest) -> WKNavigation? {
        request.url.map { loaded.append($0) }
        return super.load(request)
    }

    /// While true, the page's answers wait for `answerHeldScripts()`, as a busy page answers a moment later.
    var holdsAnswers = false
    private var heldAnswers: [() -> Void] = []

    override func evaluateJavaScript(_ javaScriptString: String, completionHandler: (@MainActor (Any?, Error?) -> Void)?) {
        evaluated.append(javaScriptString)
        let answer: () -> Void = { [settled, reply] in completionHandler?(javaScriptString == PageScripts.visitSettled ? settled : reply, nil) }
        if holdsAnswers { heldAnswers.append(answer) } else { answer() }
    }

    func answerHeldScripts() {
        let answers = heldAnswers
        heldAnswers = []
        answers.forEach { $0() }
    }

}

extension String {
    /// Whether this script mentions `address`. The app writes addresses into its
    /// scripts as JSON, which escapes each slash, so `https://app.example.com/inbox`
    /// appears as `https:\/\/app.example.com\/inbox`; this matches either form.
    func mentions(_ address: String) -> Bool {
        contains(address) || contains(address.replacingOccurrences(of: "/", with: "\\/"))
    }

    func isVisit(to address: String) -> Bool {
        contains("visitLocationWithOptionsAndRestorationIdentifier") && mentions(address)
    }
}

/// Hosts a navigator's navigation controller in a real window.
///
/// `present` is a no-op on a view controller outside a window hierarchy, and
/// `presentedViewController` stays nil — so without this, any test of a handler that
/// presents a sheet can only claim it did not trap. Retain it for the test's duration.
final class WindowHost {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

    init(_ navigator: Navigator) {
        window.rootViewController = navigator.activeNavigationController
        window.makeKeyAndVisible()
    }

    var presented: UIViewController? {
        window.rootViewController?.presentedViewController
    }

    deinit {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
    }
}

/// A real Navigator pointed at a harmless start location. The handlers only hold
/// a weak reference and call route(), so nothing needs to be stubbed.
enum TestNavigator {
    static func make() -> Navigator {
        Navigator(configuration: .init(
            name: "test",
            startLocation: URL(string: "https://app.example.com/app")!
        ))
    }

    /// A navigator whose web view records what the app evaluates on it.
    static func spying(file: StaticString = #filePath, line: UInt = #line) throws -> (navigator: Navigator, webView: SpyWebView) {
        let previous = Hotwire.config.makeCustomWebView
        Hotwire.config.makeCustomWebView = { configuration in
            SpyWebView(frame: .zero, configuration: configuration)
        }
        defer { Hotwire.config.makeCustomWebView = previous }

        let navigator = make()
        // Throwing rather than trapping: if the Hotwire hook stops being honoured,
        // every caller is about to assert nothing, and that should fail one test
        // rather than take the whole run down.
        let spy = try XCTUnwrap(
            navigator.session.webView as? SpyWebView,
            "Hotwire.config.makeCustomWebView did not yield a SpyWebView",
            file: file, line: line
        )
        return (navigator, spy)
    }

    /// Navigator is public but not open, so it can't be subclassed from the test
    /// module. Routing consults the NavigatorDelegate, so the delegate is where
    /// a test can observe that navigation actually happened.
    ///
    /// The caller must retain the returned delegate — Navigator holds it weakly.
    static func recording() -> (navigator: Navigator, recorder: RecordingNavigatorDelegate) {
        let recorder = RecordingNavigatorDelegate()
        let navigator = Navigator(
            configuration: .init(
                name: "test",
                startLocation: URL(string: "https://app.example.com/app")!
            ),
            delegate: recorder
        )
        return (navigator, recorder)
    }
}

/// Records what a handler actually routed to, so tests can assert navigation
/// happened rather than only that a URL could have been built. Rejects every
/// proposal so no view controller is built and no UI is touched.
final class RecordingNavigatorDelegate: NavigatorDelegate {
    private(set) var proposedURLs: [URL] = []
    /// Recorded alongside the URL: without it, a handler that swapped .replace for
    /// .advance — pushing a page instead of replacing it — looks identical.
    private(set) var proposedActions: [VisitAction] = []

    func handle(proposal: VisitProposal, from navigator: Navigator) -> ProposalResult {
        proposedURLs.append(proposal.url)
        proposedActions.append(proposal.options.action)
        return .reject
    }
}

/// WKScriptMessage has no public initialiser, so the handlers can only be
/// driven by subclassing it and overriding the one property they read.
/// It must not hold anything more: on iOS 26, freeing a subclass that stores
/// extra values, such as a web view or a faked WKFrameInfo, crashes the tests.
final class FakeScriptMessage: WKScriptMessage {
    private let stubbedBody: Any

    init(body: Any) {
        self.stubbedBody = body
        super.init()
    }

    override var body: Any { stubbedBody }

    /// The web view that sent the message. A message built here has none, and
    /// asking WebKit's own getter for it crashes rather than answering nil, so
    /// handlers fall back to their page's web view, as they do when it has gone.
    override var webView: WKWebView? { nil }
}

/// URLs that exercise PagePoolNavigator's "leave the app" branch without actually
/// launching anything.
///
/// Tests replace PagePoolNavigator's opener, but if one is ever missed these still
/// open nothing. On the simulator an https URL launches Safari, which
/// backgrounds the test host mid-suite and stalls the UIView animations later
/// tests wait on. Mail and Phone are not installed on the simulator and a
/// made-up scheme has no handler.
enum UnlaunchableURL {
    static let all = [
        "mailto:support@example.com",
        "tel:+61400000000",
        "x-page-pool-no-such-scheme://reports"
    ]
}

/// What tests ask of the pool that the app never does.
extension PagePool {
    var showingError: Set<Int> { navigation.showingError }

    func visitInPlace(_ hostId: Int, _ address: String) {
        guardian.run { navigation.visitInPlace(hostId, address) }
    }

    func letGoAfterItsWebViewEnded(_ hostId: Int, loadAgainIfKept: Bool = false) {
        guardian.run { webViewEnds.letGo(hostId, loadAgainIfKept: loadAgainIfKept) }
    }

    /// As `prepare` notes a web view, since a test can't end a web view's process.
    func noteSessionWebView(_ webView: WKWebView, of hostId: Int) {
        guardian.run { webViewEnds.note(webView, of: hostId) }
    }
}

extension PagePoolState {
    /// The app takes every back from the page on screen, so only tests ask this.
    var canGoBack: Bool { loadingHostId != nil || stackEntries.count > 1 }
}

class SiteTestCase: XCTestCase {
    static let startURL = URL(string: "https://app.example.com/app/home")!
    static let siteConfig = #"{"scope":"/app/","sparePath":"/app/page_pool/spare","signInPaths":["/login/auth_from_access_token/","/login/auth_from_dynamic_magic_link/"],"ignoredQueryParams":["locale","time_format"]}"#

    override func setUp() {
        super.setUp()
        PagePoolSettings.trustOrigin(of: Self.startURL)
        PagePoolSettings.read(Self.siteConfig)
    }

    override func tearDown() {
        PagePoolSettings.reset()
        super.tearDown()
    }
}
