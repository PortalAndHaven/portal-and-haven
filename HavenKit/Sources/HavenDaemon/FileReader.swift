import Darwin
import Foundation
import HavenCore
import HavenWire
import Synchronization

// Reads the files that Portal asks for, away from the thread of the loop. A file on a network disk
// or in iCloud can take minutes, and macOS can first ask the user for a permission. Haven must
// serve its other clients and follow its sessions in that time.
//
// The log gets no name, no path and no byte of a file.
final class FileReader {
    struct Limits {
        // Portal opens one file at a time for each session.
        var ofOneClient = 4
        // A read of a disk that does not answer cannot be stopped. So the reads of a client that is
        // gone count here too.
        var ofHaven = 16
        // After this time the client gets an answer. The read continues, so iCloud can still get
        // the file for the next try.
        var time = Duration.seconds(60)
    }

    struct Answer {
        let client: ObjectIdentifier
        let frame: [UInt8]
    }

    private struct Job {
        let client: ObjectIdentifier
        let request: Int
        let deadline: ContinuousClock.Instant
        // What the user reads after the deadline.
        let late: String
    }

    // The reads that are done. The other threads give them here. One byte in the pipe wakes the
    // poll of the loop.
    private final class DoneReads: Sendable {
        let descriptor: Int32
        private let wake: Int32
        private let frames = Mutex<[(job: Int, frame: [UInt8])]>([])

        init() throws {
            var ends: [Int32] = [-1, -1]
            guard pipe(&ends) == 0 else {
                throw SystemError("pipe")
            }
            (descriptor, wake) = (ends[0], ends[1])
            for end in ends {
                _ = fcntl(end, F_SETFD, FD_CLOEXEC)
                _ = fcntl(end, F_SETFL, O_NONBLOCK)
            }
        }

        // The last read that still runs can be the last owner of this.
        deinit {
            Descriptor.close(descriptor)
            Descriptor.close(wake)
        }

        func add(_ frame: [UInt8], of job: Int) {
            frames.withLock { $0.append((job, frame)) }
            var byte: UInt8 = 1
            _ = Darwin.write(wake, &byte, 1)
        }

        func take() -> [(job: Int, frame: [UInt8])] {
            var buffer = [UInt8](repeating: 0, count: 64)
            while case .bytes = Descriptor.read(descriptor, into: &buffer) {}
            return frames.withLock { frames in
                defer { frames = [] }
                return frames
            }
        }
    }

    private let limits: Limits
    private let queue = DispatchQueue(label: "haven.file-reader", qos: .userInitiated, attributes: .concurrent)
    private let done: DoneReads
    private var lastJob = 0
    // The reads that a client still waits for.
    private var jobs: [Int: Job] = [:]
    private var readsThatRun = 0

    init(limits: Limits = Limits()) throws {
        self.limits = limits
        done = try DoneReads()
    }

    // Readable when an answer waits.
    var descriptor: Int32 { done.descriptor }

    var nextDeadline: ContinuousClock.Instant? {
        jobs.values.map(\.deadline).min()
    }

    func read(_ request: ReadFile, of file: GivenFile, for client: ObjectIdentifier, now: ContinuousClock.Instant) throws(FileReadError) {
        try start(for: client, request: request.request, now: now) {
            do throws(FileReadError) {
                return LinkFrame.encode(.filePiece(try file.piece(request)))
            } catch {
                return Self.failure("\(error)", request: request.request)
            }
        }
    }

    func start(for client: ObjectIdentifier, request: Int, late: String = "\(FileReadError.takesTooLong)", now: ContinuousClock.Instant, _ read: @escaping @Sendable () -> [UInt8]) throws(FileReadError) {
        guard readsThatRun < limits.ofHaven, jobs.values.count(where: { $0.client == client }) < limits.ofOneClient else {
            throw .tooManyAtTheSameTime
        }
        lastJob += 1
        let job = lastJob
        jobs[job] = Job(client: client, request: request, deadline: now + limits.time, late: late)
        readsThatRun += 1
        queue.async { [done] in
            done.add(read(), of: job)
        }
    }

    func answers(now: ContinuousClock.Instant) -> [Answer] {
        var answers: [Answer] = []
        for (job, frame) in done.take() {
            readsThatRun -= 1
            if let job = jobs.removeValue(forKey: job) {
                answers.append(Answer(client: job.client, frame: frame))
            }
        }
        for (id, job) in jobs where now >= job.deadline {
            jobs[id] = nil
            answers.append(Answer(client: job.client, frame: Self.failure(job.late, request: job.request)))
        }
        return answers
    }

    // The connection of the client closed. A new client can get the same identifier, and it must not
    // get the file.
    func forget(_ client: ObjectIdentifier) {
        jobs = jobs.filter { $0.value.client != client }
    }

    private static func failure(_ reason: String, request: Int) -> [UInt8] {
        LinkFrame.encode(.failed(LinkFailure(request: request, reason: reason)))
    }
}
