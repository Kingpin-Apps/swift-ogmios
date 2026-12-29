import Synchronization

/// A lock that can be held across `await`. Waiters get it in the order they came.
final class AsyncLock: Sendable {
    private struct State {
        var isLocked = false
        var lastNumber: UInt64 = 0
        var waiters: [(number: UInt64, continuation: CheckedContinuation<Void, any Error>)] = []
    }

    private let state = Mutex(State())

    /// - Throws: `CancellationError` when the task is cancelled before it has the lock.
    func lock() async throws {
        let number = state.withLock { state in
            state.lastNumber += 1
            return state.lastNumber
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let hasLock = state.withLock { state in
                    if state.isLocked {
                        state.waiters.append((number, continuation))
                        return false
                    }
                    state.isLocked = true
                    return true
                }
                if hasLock {
                    continuation.resume()
                } else if Task.isCancelled {
                    // The cancellation handler may have run before the waiter was added.
                    cancel(number)
                }
            }
        } onCancel: {
            cancel(number)
        }
    }

    func unlock() {
        let next = state.withLock { state in
            guard !state.waiters.isEmpty else {
                state.isLocked = false
                return CheckedContinuation<Void, any Error>?.none
            }
            return state.waiters.removeFirst().continuation
        }
        next?.resume()
    }

    private func cancel(_ number: UInt64) {
        let waiter = state.withLock { state in
            state.waiters.firstIndex { $0.number == number }.map { state.waiters.remove(at: $0).continuation }
        }
        waiter?.resume(throwing: CancellationError())
    }
}

/// Runs `body` and cancels it when `deadline` comes first.
/// - Throws: `OgmiosError.timeoutError` with `message` then, and anything `body` throws.
func withDeadline<Result: Sendable>(
    _ deadline: ContinuousClock.Instant,
    _ message: String,
    body: @escaping @Sendable () async throws -> Result
) async throws -> Result {
    try await withThrowingTaskGroup(of: Result.self) { group in
        group.addTask(operation: body)
        group.addTask {
            try await Task.sleep(until: deadline, clock: .continuous)
            throw OgmiosError.timeoutError(message)
        }
        defer { group.cancelAll() }
        // Never nil: the group has two tasks.
        return try await group.next()!
    }
}
