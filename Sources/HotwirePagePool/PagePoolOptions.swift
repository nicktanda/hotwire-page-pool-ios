import Foundation

/// Tests switch parts off to test one thing at a time. The app always runs with every part on.
struct PagePoolOptions {
    var waitsForSettledPage = true
    var keepsSpare = true
}
