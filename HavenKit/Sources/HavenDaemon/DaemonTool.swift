import Darwin
import Dispatch
import Foundation
import HavenCore

// The start of havend, the daemon of Haven. In this first version it only makes its folders and
// stays alive, so the Haven app can register it. The state, the keepers and the clients come next.
public enum DaemonTool {
    public static func main() {
        do {
            try HavenPaths.standard().prepare()
        } catch {
            FileHandle.standardError.write(Data("havend: \(error)\n".utf8))
            exit(1)
        }

        signal(SIGTERM, SIG_IGN)
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        stop.setEventHandler {
            exit(0)
        }
        stop.resume()

        dispatchMain()
    }
}
