#if os(macOS)
import Darwin
import Foundation

// The exact arguments of a program that runs. `ps` joins the arguments with spaces, so its text does
// not show where a path with a space ends.
package enum ProcessArguments {
    // The list starts with the program as it was started. Nil when macOS does not give the list, for
    // example for a program of a different user.
    package static func of(_ process: pid_t) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, process]
        var size = 0
        guard sysctl(&name, u_int(name.count), nil, &size, nil, 0) == 0 else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, u_int(name.count), &bytes, &size, nil, 0) == 0 else {
            return nil
        }
        return arguments(in: Array(bytes.prefix(size)))
    }

    // macOS gives the number of arguments and the path of the program. Zero bytes follow. Then comes
    // each argument with a zero byte at its end, and after the last one the variables of the program.
    static func arguments(in bytes: [UInt8]) -> [String]? {
        guard bytes.count > MemoryLayout<Int32>.size else {
            return nil
        }
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var rest = bytes[MemoryLayout<Int32>.size...].drop { $0 != 0 }.drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < count, !rest.isEmpty {
            let argument = rest.prefix { $0 != 0 }
            arguments.append(String(decoding: argument, as: UTF8.self))
            rest = rest.dropFirst(argument.count + 1)
        }
        return arguments
    }
}
#endif
