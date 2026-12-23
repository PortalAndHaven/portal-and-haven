#if os(macOS)
import Darwin
import Foundation
import HavenCore
import Security

// Who may use the socket of the daemon, and the socket of Portal for the Mac: only a program of the
// same macOS user. When the owner of the socket is signed by a developer team, the program must also
// be signed by that team. A build without a team has no signature to compare. So it checks only the
// user.
package struct ClientCheck: Sendable {
    // The team of the owner of the socket. Nil for a build without a team.
    package let team: String?

    package init(team: String?) {
        self.team = team
    }

    package static func ofThisProgram() -> ClientCheck {
        ClientCheck(team: ownTeam())
    }

    // Nil when the client may connect. Otherwise the reason for the client.
    package func refusal(for descriptor: Int32) -> String? {
        guard UnixSocket.peerIsCurrentUser(descriptor) else {
            return "Haven only accepts apps from the same user account on this Mac."
        }
        guard let team else {
            return nil
        }
        guard Self.peer(of: descriptor, isSignedBy: team) else {
            return "Haven only accepts apps from its own developer."
        }
        return nil
    }

    // macOS gives the token of the process at the other end of the socket. A check by the process
    // id is not safe, because a new process can get the same id.
    private static func peer(of descriptor: Int32, isSignedBy team: String) -> Bool {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return false
        }

        let attributes = [kSecGuestAttributeAudit: Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else {
            return false
        }

        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else {
            return false
        }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private static func ownTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess else {
            return nil
        }
        return (information as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
#endif
