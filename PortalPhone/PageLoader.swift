import HavenClient
import HavenWire
import WebKit

// Gives WebKit the text of an HTML file and the files next to it that its page asks for. Those files come
// from the Mac with Haven, one after the other. Nothing of them stays on this device.
final class PageLoader: NSObject, WKURLSchemeHandler {
    // Haven reads 4 files at the same time for one device, and the user can open a different file.
    private static let mostAtTheSameTime = 2

    private final class Load {
        let task: any WKURLSchemeTask
        let file: PageFile
        // WebKit accepts nothing for a task that it stopped.
        var isStopped = false
        var hasItsHeaders = false
        var work: Task<Void, Never>?

        init(_ task: any WKURLSchemeTask, _ file: PageFile) {
            self.task = task
            self.file = file
        }
    }

    private let text: String
    private let address: URL
    private let folder: PageFolder?
    private let hasInternet: Bool
    private var waiting: [Load] = []
    private var running: [Load] = []
    private var allowance = PageAllowance()

    init(text: String, address: URL, folder: PageFolder?, hasInternet: Bool) {
        self.text = text
        self.address = address
        self.folder = folder
        self.hasInternet = hasInternet
    }

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        if PageFile.isThePage(url, at: address) {
            allowance.startAgainForAPage()
            do {
                try answer(task, url, PageFile.headersOfThePage(hasInternet: hasInternet))
                task.didReceive(Data(text.utf8))
                task.didFinish()
            } catch {
                task.didFailWithError(error)
            }
            return
        }
        guard folder != nil, let file = PageFile(url), allowance.allowsOneMoreFile() else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        waiting.append(Load(task, file))
        startTheNext()
    }

    // Haven finishes a read that Portal does not need anymore. So such a read keeps its place here. Without
    // that, a page that loads itself again and again takes all places of Haven.
    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {
        for load in waiting + running where load.task === task {
            load.isStopped = true
        }
        waiting.removeAll { $0.isStopped }
    }

    // WebKit stops no task when its view goes away.
    func close() {
        waiting = []
        for load in running {
            load.isStopped = true
            load.work?.cancel()
        }
    }

    private func startTheNext() {
        while running.count < Self.mostAtTheSameTime, !waiting.isEmpty {
            let load = waiting.removeFirst()
            running.append(load)
            load.work = Task {
                await get(load)
                running.removeAll { $0 === load }
                startTheNext()
            }
        }
    }

    private func get(_ load: Load) async {
        do {
            try await folder?.read(load.file) { [weak self] piece in
                try await self?.give(piece.bytes, of: piece.size, isLast: piece.isLast, to: load)
            }
        } catch {
            if !load.isStopped {
                load.task.didFailWithError(error)
            }
        }
    }

    private func give(_ bytes: Data, of size: Int, isLast: Bool, to load: Load) throws {
        guard !load.isStopped, let url = load.task.request.url else {
            throw CancellationError()
        }
        guard allowance.allowsMoreBytes(bytes.count) else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        if !load.hasItsHeaders {
            load.hasItsHeaders = true
            try answer(load.task, url, load.file.headers(size: size))
        }
        load.task.didReceive(bytes)
        if isLast {
            load.task.didFinish()
        }
    }

    // WebKit takes no bytes without a response, and a page without its headers would have no sandbox.
    private func answer(_ task: any WKURLSchemeTask, _ url: URL, _ headers: [String: String]) throws {
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers) else {
            throw URLError(.badServerResponse)
        }
        task.didReceive(response)
    }
}
