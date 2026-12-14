import UIKit

/// What the pool tells the app around it, so the pool itself knows nothing of the bottom bar or the spinner.
protocol PagePoolHost: AnyObject {
    /// `source`'s page came on screen. `url` is nil for a page still on its first load.
    func pageShown(source: String, at url: URL?)

    func pageDropped(source: String)

    func pagesReset()

    func pageFailed(source: String)

    /// Shows the spinner over the page on screen while another loads behind it.
    func showLoading()

    func hideLoading()
}
