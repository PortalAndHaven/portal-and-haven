#if DEBUG
import Foundation

// A debug build writes what the terminal view does to the file `debug.log` in the Documents
// folder of the app: each layout, each size of the engine and each block of output. A problem
// that shows only on a real iPhone can then be read from the file. This command gets the file:
// xcrun devicectl device copy from --device <id> --domain-type appDataContainer
//     --domain-identifier nl.roodfruit.portal.dev --source Documents/debug.log --destination <file>
nonisolated enum DebugLog {
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appending(path: "debug.log")
    private static let queue = DispatchQueue(label: "portal.debug-log")
    private static let start = Date.now
    private static let mostBytes = 1_000_000

    static func write(_ line: String) {
        let seconds = Date.now.timeIntervalSince(start)
        queue.async {
            let text = String(format: "%8.2f ", seconds) + line + "\n"
            let path = file.path(percentEncoded: false)
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
            guard size < mostBytes, let handle = FileHandle(forWritingAtPath: path) else {
                try? Data(text.utf8).write(to: file)
                return
            }
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        }
    }

    // The network connections of the iPhone at this moment: the name that iOS gives, the
    // address and the word "tunnel" for a connection from one point to one other point. Portal
    // must tell a VPN that is off from a Mac that does not answer. Only a real iPhone shows how
    // a VPN and the mobile network look in this list.
    static func writeNetworks() {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else {
            write("networks: iOS gave no list")
            return
        }
        defer { freeifaddrs(first) }

        var networks: [String] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else {
                continue
            }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            let flags = Int32(entry.pointee.ifa_flags)
            let name = String(cString: entry.pointee.ifa_name)
            let text = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            networks.append("\(name) \(text)\(flags & IFF_UP == 0 ? " down" : "")\(flags & IFF_POINTOPOINT == 0 ? "" : " tunnel")")
        }
        write("networks: " + networks.joined(separator: ", "))
    }
}
#endif
