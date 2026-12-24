import Foundation

/// Server-sent events for every browser connected to a ``LocalHTTPServer``. Return one in
/// ``HTTPResponse/events`` and the connection stays open, sending what is published from
/// then on.
public final class EventChannel: @unchecked Sendable {
    private let condition = NSCondition()
    private var published: [String] = []
    private var isClosed = false

    public init() {}

    /// Sends an event with this name to every connection.
    public func publish(_ name: String) {
        condition.withLock {
            published.append(name)
            condition.broadcast()
        }
    }

    /// Ends every connection.
    public func close() {
        condition.withLock {
            isClosed = true
            condition.broadcast()
        }
    }

    /// Where a new connection starts: it gets only what is published after this.
    var end: Int { condition.withLock { published.count } }

    /// The events after `position`, waiting up to `timeout` for one; nil once closed.
    func events(after position: Int, timeout: TimeInterval) -> [String]? {
        condition.withLock {
            let deadline = Date().addingTimeInterval(timeout)
            while !isClosed, published.count == position, condition.wait(until: deadline) {}
            return isClosed ? nil : Array(published[position...])
        }
    }
}
