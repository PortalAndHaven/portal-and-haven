import HavenClient
import HavenLink

// The demo of Portal: a sample Haven inside this app, for a person who has no Mac with Haven. The
// screens show it as each other Haven. It is in no list, in no setting and in no keychain item.
final class PhoneDemo {
    private static let scope = "-demo"

    let haven: PairedHaven
    let portal: PortalModel
    // The tab Settings shows these during the demo. They go away with the demo.
    let settings = PhoneSettings(isKept: false)
    private let sample = DemoHaven()

    init(deviceName: String) {
        var haven = PairedHaven(id: sample.info.id, name: sample.info.name, addresses: [], port: 0)
        haven.macKind = .laptop
        self.haven = haven
        portal = PortalModel(
            connection: HavenConnection(demo: sample, name: deviceName, device: ThisDevice.kind),
            route: .demo(sample),
            scope: Self.scope,
            isKept: false
        )
    }

    func setInUse(_ inUse: Bool) {
        inUse ? portal.startConnection() : portal.stopConnection()
    }

    // The config file of the terminal goes too.
    func close() {
        portal.close()
        sample.close()
        Self.removeTheFileOfTheTerminal()
    }

    // iOS can stop Portal while the demo is open. The next start then removes the file.
    static func removeTheFileOfTheTerminal() {
        PortalModel.removeStoredState(scope: scope)
    }
}
