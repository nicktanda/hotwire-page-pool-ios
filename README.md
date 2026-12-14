# hotwire-page-pool-ios

The page pool for Hotwire Native iOS: instant navigation by keeping several pages alive, each in its own web view, and loading likely next pages out of sight. See [hotwire-page-pool](https://github.com/nicktanda/hotwire-page-pool) for what it does and how the site sets it up.

It depends only on Hotwire Native iOS (1.2.2), and there is nothing to configure in the app: every setting comes from your Rails app's `config/initializers/hotwire_page_pool.rb`, through the pages it serves.

## Install

Add the package in Xcode, or in `Package.swift`:

```swift
.package(url: "https://github.com/nicktanda/hotwire-page-pool-ios", from: "0.1.0")
```

Create a `PagePoolNavigator` in place of a `Navigator`:

```swift
import HotwirePagePool

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private lazy var pagePool = PagePoolNavigator(rootURL: URL(string: "https://example.com/app")!)

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: windowScene)
        window?.rootViewController = pagePool.rootViewController
        window?.makeKeyAndVisible()
        pagePool.start()
    }
}
```

That's all. The navigator:

- adds `page-pool: 2` to the user agent, so your site knows the app has the pool
- holds the pages on screen in `rootViewController`
- uses `PagePoolWebViewController` as Hotwire's default screen
- trusts only the origin of `rootURL`: the pool's scripts and messages count on that origin only, and other origins open outside the app

The pool stays off until a page from your site says it's on, so an app pointed at a site without the gem behaves like any Hotwire Native app.

## When your app has more than pages

- **Your own chrome**, such as a native tab bar: subclass `PagePoolViewController`, override `layOutContentView()`, and override `pageShown`, `pageDropped`, `pagesReset` or `pageFailed` to follow the page on screen.
- **Your own screen**: subclass `PagePoolWebViewController` instead of `HotwireWebViewController`.
- **Your own message handlers** on each page: set `setUpPage`, and add them with `addForTheAppsPage` so only the app's own top frame can call them.
- **Proposals and failures**: set `delegate`; it hears them after the pool.
- **Your own route decision handlers**: register them with `registerRouteDecisionHandlers` on the navigator, not `Hotwire.registerRouteDecisionHandlers`. The navigator puts its own check first, which stops a page kept out of sight from opening Safari or another app over the page on screen.
- **A link from outside the app**, such as a notification: call `route(url)`, so back returns to the page the person was on.
- **A page signing out**: post `Notification.Name.pagePoolSignedOut` with the page's web view, and the pages from the old session go.
- **State restoration**: return `stateRestorationActivity()` from your scene delegate, and pass it back to `restore(from:)` after `start()`.

## Page scripts

The scripts the pool injects into pages (`page-pool.js`, `page-pool-navigation.js`) are written in the hotwire-page-pool repository and copied here from a release:

```sh
bin/sync-page-scripts 0.1.0      # copy from a release
bin/sync-page-scripts --check    # CI: fail if the copies differ from the release in page-scripts.version
```

`page-pool-bridge.js` and `page-pool-visits.js`, which carry the pool's messages and hand Hotwire's visits to the pool, are iOS's own.

## Tests

```sh
xcodebuild test -scheme HotwirePagePool -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
node --test Tests/js/*.test.mjs
```

## Licence

MIT
