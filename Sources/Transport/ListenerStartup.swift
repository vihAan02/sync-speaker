import Foundation
import Network

public struct PortInUseError: Error, CustomStringConvertible {
    public let port: UInt16
    public var description: String {
        "Port \(port) is already in use. Is another SyncSpeaker leader running on this Mac?"
    }
}

/// `NWListener` binds its port only after `start`, and reports the outcome to its state handler.
/// This waits for that outcome, so a listener that can't work is an error instead of a silent no-op.
enum ListenerStartup {
    /// Blocks the caller, which must not be on `queue`, until the listener has bound. A listener that takes
    /// longer than `timeout` carries on in the background.
    /// - Parameter onProblem: trouble after this returns, then nil once the listener works again.
    static func start(port: UInt16, on queue: DispatchQueue, timeout: TimeInterval = 1,
                      onProblem: @escaping @Sendable (String?) -> Void,
                      make: (NWEndpoint.Port) throws -> NWListener) throws -> NWListener {
        dispatchPrecondition(condition: .notOnQueue(queue))
        // A listener we just cancelled can hold on to the port for a moment.
        var retries = 5
        while true {
            let listener = try make(NWEndpoint.Port(rawValue: port)!)
            let startup = Startup(onProblem: onProblem)
            listener.stateUpdateHandler = { startup.update($0) }
            listener.start(queue: queue)
            guard let error = startup.wait(timeout: timeout) else { return listener }

            listener.stateUpdateHandler = nil
            listener.cancel()
            guard isPortInUse(error) else { throw error }
            guard retries > 0 else { throw PortInUseError(port: port) }
            retries -= 1
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private static func isPortInUse(_ error: NWError) -> Bool {
        if case .posix(let code) = error { return code == .EADDRINUSE }
        return false
    }

    /// Hands the first outcome to `wait` and everything after it to `onProblem`.
    private final class Startup: @unchecked Sendable {
        private let lock = NSLock()
        private let settled = DispatchSemaphore(value: 0)
        private var isSettled = false
        private var error: NWError?
        private let onProblem: @Sendable (String?) -> Void

        init(onProblem: @escaping @Sendable (String?) -> Void) {
            self.onProblem = onProblem
        }

        func update(_ state: NWListener.State) {
            switch state {
            case .ready:
                if !settle(nil) { onProblem(nil) }
            case .failed(let error):
                if !settle(error) { onProblem(error.localizedDescription) }
            case .waiting(let error):
                if isPortInUse(error), settle(error) { return }
                // No network yet, or Local Network not allowed yet: it recovers by itself.
                _ = settle(nil)
                onProblem(error.localizedDescription)
            default:
                break
            }
        }

        func wait(timeout: TimeInterval) -> NWError? {
            _ = settled.wait(timeout: .now() + timeout)
            return lock.withLock {
                isSettled = true
                return error
            }
        }

        /// False if the outcome was already known.
        private func settle(_ error: NWError?) -> Bool {
            lock.withLock {
                if isSettled { return false }
                isSettled = true
                self.error = error
                settled.signal()
                return true
            }
        }
    }
}
