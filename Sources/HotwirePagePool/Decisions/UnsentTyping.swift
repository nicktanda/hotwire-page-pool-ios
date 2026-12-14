import Foundation

/// The pages holding something the user has typed but not sent in any text
/// field, as page-pool.js reports it. The pool reuses and drops these pages
/// last, so what was typed usually survives. It isn't a guarantee: when the
/// pool can't open another page and every page out of sight holds typing, one
/// of them is reused, which loses its typing just as tapping a link did before
/// the pool.
final class UnsentTyping {
    private var hosts = Set<Int>()

    func set(_ hostId: Int, typing: Bool) {
        if typing { hosts.insert(hostId) } else { hosts.remove(hostId) }
    }

    func has(_ hostId: Int) -> Bool { hosts.contains(hostId) }

    func forget(_ hostId: Int) {
        hosts.remove(hostId)
    }
}
