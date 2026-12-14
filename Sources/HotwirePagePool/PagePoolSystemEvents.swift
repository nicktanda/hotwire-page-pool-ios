import UIKit
import WebKit

/// Passes on what iOS announces app-wide that the pool responds to: memory
/// warnings, the app leaving and coming back to the screen, and a page signing out.
final class PagePoolSystemEvents {
    private var observers: [NSObjectProtocol] = []
    private let center: NotificationCenter

    init(
        center: NotificationCenter = .default,
        memoryWarning: @escaping () -> Void,
        enteredBackground: @escaping () -> Void,
        willEnterForeground: @escaping () -> Void,
        signedOut: @escaping (WKWebView?) -> Void
    ) {
        self.center = center
        observers = [
            center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                memoryWarning()
            },
            center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                enteredBackground()
            },
            center.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                willEnterForeground()
            },
            center.addObserver(forName: .pagePoolSignedOut, object: nil, queue: .main) { note in
                signedOut(note.object as? WKWebView)
            }
        ]
    }

    deinit {
        observers.forEach(center.removeObserver)
    }
}

public extension Notification.Name {
    /// Post this, with the page's web view as the object, when a page signs the person out. Every other page shows
    /// the old session, so they go.
    static let pagePoolSignedOut = Notification.Name("HotwirePagePoolSignedOut")
}
