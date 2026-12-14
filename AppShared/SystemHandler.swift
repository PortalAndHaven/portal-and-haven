import Foundation

// A completion handler that the system gives to a delegate method, for example for a
// notification. The system does its own work inside the handler, and UIKit stops the app when
// that work runs on a thread other than the main thread. The `async` form of such a delegate
// method calls the handler on the thread where the method ended, which is not the main thread.
// So a delegate method takes the handler itself, keeps it in this box and calls it on the main
// actor.
nonisolated struct SystemHandler<Value>: @unchecked Sendable {
    private let handler: (Value) -> Void

    init(_ handler: @escaping (Value) -> Void) {
        self.handler = handler
    }

    @MainActor
    func call(_ value: Value) {
        handler(value)
    }
}

extension SystemHandler where Value == Void {
    @MainActor
    func call() {
        handler(())
    }
}
