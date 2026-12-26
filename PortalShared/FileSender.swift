import Foundation
import HavenClient
import HavenCore
import Observation

// Sends the files that the user pastes or drops in one session to the Haven of that session, and
// gives their paths there for the paste. It is for a file that the program in the session cannot
// open by a path: a file of a different device, or an image of the clipboard.
//
// The view of the session has one of these. It calls `stop` when its terminal goes away.
@Observable
final class FileSender {
    private struct Batch {
        let files: [OutgoingFile]
        let session: SessionID
        let portal: PortalModel
        let paste: (String) -> Void
    }

    // A short send shows nothing. A note that comes and goes at once only distracts.
    private static let waitBeforeTheNote = Duration.milliseconds(400)

    // The files of each paste and each drop, in the order of the user. The first one is on its
    // way now.
    private var batches: [Batch] = []
    private var takesLong = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var wait: Task<Void, Never>?

    // Nothing is on its way anymore: each file is there, a request failed, or `stop` ended the work.
    @ObservationIgnored var onEnd: () -> Void = {}

    var isSending: Bool {
        !batches.isEmpty
    }

    // "Sending image…", or nil when nothing must show.
    var note: String? {
        guard takesLong, isSending else {
            return nil
        }
        return OutgoingFile.progressText(for: batches.flatMap(\.files))
    }

    // `paste` gets the paths with an escape for the shell and a space between them. It gets
    // nothing after a problem, which shows as the problem of the model, and nothing after `stop`.
    func send(_ files: [OutgoingFile], for session: SessionID, to portal: PortalModel, paste: @escaping (String) -> Void) {
        guard !files.isEmpty else {
            return
        }
        batches.append(Batch(files: files, session: session, portal: portal, paste: paste))
        guard work == nil else {
            return
        }
        work = Task {
            await sendEachBatch()
        }
        wait = Task {
            try? await Task.sleep(for: Self.waitBeforeTheNote)
            if !Task.isCancelled {
                takesLong = true
            }
        }
    }

    // The terminal is gone. Nothing is pasted anymore, and what did not go yet stays here.
    func stop() {
        work?.cancel()
        end()
    }

    private func sendEachBatch() async {
        while let batch = batches.first {
            do {
                let paths = try await batch.portal.send(batch.files, for: batch.session)
                // After a stop, the state is of a later send.
                guard !Task.isCancelled else {
                    return
                }
                batch.paste(ShellWord.words(for: paths))
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                batch.portal.problem = error.localizedDescription
            }
            batches.removeFirst()
        }
        end()
    }

    private func end() {
        wait?.cancel()
        wait = nil
        work = nil
        takesLong = false
        batches = []
        onEnd()
    }
}
