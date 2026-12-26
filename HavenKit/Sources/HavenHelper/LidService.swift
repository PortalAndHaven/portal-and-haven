import Foundation

// What havend can ask of the helper. The helper runs as an administrator, so it does nothing else.
//
// `hasExternalDisplay` tells what the helper cannot see itself: only a program of the user can ask
// macOS for the displays. Each answer is true when the Mac is in the state that havend asked for.
@objc package protocol LidService {
    // Counts for `LidKeeper.leaseTime`. So havend asks again before that time ends.
    func keepAwake(hasExternalDisplay: Bool, reply: @escaping @Sendable (Bool) -> Void)
    func letGo(hasExternalDisplay: Bool, reply: @escaping @Sendable (Bool) -> Void)
}
