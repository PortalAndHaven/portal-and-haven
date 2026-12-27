import HavenClient
import Observation

// What a session on the screen has besides the screen itself. A window of the iPad that gets narrow
// or wide shows the same session on a new screen. That screen takes these parts over, so the files
// on their way still arrive, an open file stays open and the keyboard stays as it was.
@Observable
final class SessionParts {
    let route: SessionRoute
    let controls = TerminalControls()
    // The images and the files on their way to the Haven of the session.
    let sender = FileSender()
    let opener = FileOpener()
    var shownFile: ShownFile?
    // The screens that show the session with these parts: two of them for a moment during a change.
    @ObservationIgnored var screens = 0

    init(of route: SessionRoute) {
        self.route = route
    }

    // The new screen of the session shows the same copy of the file, so the copy stays for it.
    func viewerDisappeared(of shown: ShownFile) {
        if shownFile?.id != shown.id {
            shown.file.remove()
        }
    }

    func stop() {
        sender.stop()
        opener.stop()
        shownFile?.file.remove()
        shownFile = nil
    }
}
