import WebKit

/// Lets a message through only when the top frame on the app's own
/// origin sent it. iOS gives message handlers to every frame whatever its site,
/// so an embedded frame or a sign-in provider could otherwise sign the app in
/// somewhere else or change where it points.
final class AppPageMessages: NSObject, WKScriptMessageHandler {
    private let handler: WKScriptMessageHandler

    init(_ handler: WKScriptMessageHandler) {
        self.handler = handler
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        pass(mainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host, port: origin.port) {
            handler.userContentController(userContentController, didReceive: message)
        }
    }

    func pass(mainFrame: Bool, scheme: String, host: String, port: Int, to deliver: () -> Void) {
        guard Self.fromTheAppsPage(mainFrame: mainFrame, scheme: scheme, host: host, port: port) else { return }
        deliver()
    }

    static func fromTheAppsPage(mainFrame: Bool, scheme: String, host: String, port: Int) -> Bool {
        mainFrame && isAppSite(scheme: scheme, host: host, port: port)
    }
}

/// Lets tests see which scripts and message handlers a web view was given.
protocol MessageHandlerRegistry {
    func add(_ scriptMessageHandler: WKScriptMessageHandler, name: String)
    func addForTheAppsPage(_ handler: WKScriptMessageHandler, name: String)
    func addUserScript(_ userScript: WKUserScript)
}

extension WKUserContentController: MessageHandlerRegistry {
    func addForTheAppsPage(_ handler: WKScriptMessageHandler, name: String) {
        add(AppPageMessages(handler), name: name)
    }
}
