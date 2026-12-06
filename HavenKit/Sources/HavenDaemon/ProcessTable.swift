import Darwin

// The processes of this Mac at one moment: each process id with the id of its parent. One table
// serves each session of one measurement, so the daemon asks macOS for the list one time.
struct ProcessTable {
    let parents: [pid_t: pid_t]

    private static let attempts = 3
    // The list can grow between the question for its size and the question for its content.
    private static let spareEntries = 64

    static func current() -> ProcessTable {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let entrySize = MemoryLayout<kinfo_proc>.stride

        for _ in 0..<attempts {
            var size = 0
            guard sysctl(&name, u_int(name.count), nil, &size, nil, 0) == 0 else {
                break
            }

            var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / entrySize + spareEntries)
            size = entries.count * entrySize
            guard sysctl(&name, u_int(name.count), &entries, &size, nil, 0) == 0 else {
                continue
            }

            let pairs = entries.prefix(size / entrySize).map { ($0.kp_proc.p_pid, $0.kp_eproc.e_ppid) }
            return ProcessTable(parents: Dictionary(pairs) { first, _ in first })
        }
        return ProcessTable(parents: [:])
    }

    func contains(_ process: pid_t) -> Bool {
        parents[process] != nil
    }

    // Each program that the shell started counts: in the foreground, in the background, and after
    // Ctrl+Z. The end of the shell stops each one. The Terminal app of macOS uses the same rule.
    // When macOS gives no answer, the answer is yes, so Portal asks before it ends the session.
    func holdsAProgram(_ shell: pid_t) -> Bool {
        guard contains(shell) else {
            return true
        }
        return family(of: shell).count > 1
    }

    // The process and each process that descends from it. A process that left its parent does not
    // count. A program that makes itself a background service does that.
    func family(of process: pid_t) -> [pid_t] {
        guard process > 0, contains(process) else {
            return []
        }

        var children: [pid_t: [pid_t]] = [:]
        for (child, parent) in parents where child != parent {
            children[parent, default: []].append(child)
        }

        var family = [process]
        var seen: Set<pid_t> = [process]
        var next = 0
        while next < family.count {
            for child in children[family[next]] ?? [] where seen.insert(child).inserted {
                family.append(child)
            }
            next += 1
        }
        return family
    }

    // The physical footprint in bytes. It is the number that Activity Monitor shows as "Memory".
    // Zero means that the process is gone or that macOS does not give its numbers to this user.
    static func footprint(of process: pid_t) -> UInt64 {
        var usage = rusage_info_current()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(process, RUSAGE_INFO_CURRENT, $0)
            }
        }
        return result == 0 ? usage.ri_phys_footprint : 0
    }
}
