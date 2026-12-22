import Foundation
import HavenClient
import HavenCore
import Observation

extension OpenedFiles {
    static let ofPortal = OpenedFiles(app: Bundle.main.bundleIdentifier ?? "Portal")
}

// Gets the file that the user chose in the terminal of one session, for a session on a different
// device than Portal. The view of the session has one of these. It calls `stop` when it goes away.
@Observable
final class FileOpener {
    // A short wait shows nothing. A note that comes and goes at once only distracts.
    private static let waitBeforeTheNote = Duration.milliseconds(400)

    private var takesLong = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var wait: Task<Void, Never>?

    // Nil when nothing must show.
    var note: String? {
        takesLong ? "Opening file…" : nil
    }

    // `show` gets the copy and must remove it later. It gets nothing after a problem, which shows as
    // the problem of the model, and nothing after `stop`. A second file takes the place of a first
    // one that is still on its way.
    func open(_ path: String, of session: SessionID, in portal: PortalModel, show: @escaping (OpenedFile) -> Void) {
        stop()
        OpenedFiles.ofPortal.removeOld()
        work = Task {
            do {
                let file = try await portal.open(path, of: session, into: .ofPortal)
                guard !Task.isCancelled else {
                    file.remove()
                    return
                }
                show(file)
            } catch {
                // After a stop, the state is of a later file.
                guard !Task.isCancelled else {
                    return
                }
                portal.problem = error.localizedDescription
            }
            stop()
        }
        wait = Task {
            try? await Task.sleep(for: Self.waitBeforeTheNote)
            if !Task.isCancelled {
                takesLong = true
            }
        }
    }

    func stop() {
        work?.cancel()
        wait?.cancel()
        work = nil
        wait = nil
        takesLong = false
    }
}
