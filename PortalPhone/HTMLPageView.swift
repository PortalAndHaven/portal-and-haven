import HavenClient
import HavenCore
import Network
import SwiftUI
import WebKit

// The screens "Session · iPhone · File · HTML" and "· Internet off". This shows a file and is no browser:
// the scripts of the page run, the page has no internet, and it never goes to a different page.
struct HTMLPageView: View {
    private struct Rules {
        let list: WKContentRuleList
        let allowTheInternet: Bool
    }

    let page: HTMLPage
    let name: String
    // The files next to the HTML file. Nil when Portal does not know where it is.
    let folder: PageFolder?
    let scale: Double
    @Binding var hasInternet: Bool
    // Shows the text of the file, for a page that WebKit cannot show.
    let showText: () -> Void
    // Nil until WebKit read the rules. Without them, the page could load everything.
    @State private var rules: Rules?
    @State private var linkToOpen: URL?
    @State private var lastQuestionClosedAt: ContinuousClock.Instant?

    var body: some View {
        VStack(spacing: 0) {
            if page.needsTheInternet, !hasInternet {
                InternetNote {
                    hasInternet = true
                }
            }
            ZStack {
                if let rules, rules.allowTheInternet == hasInternet, let address = PageFile.address(ofThePageNamed: name) {
                    WebPage(
                        text: page.text,
                        address: address,
                        folder: folder,
                        scale: scale,
                        rules: rules.list,
                        hasInternet: hasInternet,
                        lastQuestionClosedAt: lastQuestionClosedAt,
                        openLink: { linkToOpen = $0 },
                        fail: showText
                    )
                    .id(hasInternet)
                } else {
                    Spinner(size: 20)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: hasInternet) {
            let name = hasInternet ? "page-with-internet" : "page-without-internet"
            let text = hasInternet ? HTMLPageRules.withTheInternet : HTMLPageRules.withoutTheInternet
            let list = try? await WKContentRuleListStore.default()?.compileContentRuleList(forIdentifier: name, encodedContentRuleList: text)
            guard !Task.isCancelled else {
                return
            }
            guard let list else {
                showText()
                return
            }
            rules = Rules(list: list, allowTheInternet: hasInternet)
        }
        .accentBelowTheAlerts()
        // A script can press a link too. So the user sees the complete address first.
        .alert("Open this link?", isPresented: asksAboutALink, presenting: linkToOpen) { link in
            Button("Open") {
                UIApplication.shared.open(link)
            }
            Button("Cancel", role: .cancel) {}
        } message: { link in
            Text(link.absoluteString)
        }
        .textColorInTheAlerts()
    }

    private var asksAboutALink: Binding<Bool> {
        Binding(get: { linkToOpen != nil }, set: { isShown in
            if !isShown {
                linkToOpen = nil
                lastQuestionClosedAt = .now
            }
        })
    }
}

private struct InternetNote: View {
    let turnOn: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Icon(.globe, size: 20)
                .foregroundStyle(Palette.warningText)
            VStack(alignment: .leading, spacing: 1) {
                Text("Internet is off for this page")
                    .font(.system(size: 14, weight: .semibold))
                Text("Some parts may be missing. Only turn it on if you trust this file.")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Palette.warningText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: turnOn) {
                Text("Turn on")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .contentShape(Rectangle().inset(by: -14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Turn on the internet for this page")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Palette.warningFill)
    }
}

private struct WebPage: UIViewRepresentable {
    let text: String
    let address: URL
    let folder: PageFolder?
    let scale: Double
    let rules: WKContentRuleList
    let hasInternet: Bool
    let lastQuestionClosedAt: ContinuousClock.Instant?
    let openLink: (URL) -> Void
    let fail: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(page: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Some things go past the rules:
        // - A connection for a video call. Lockdown Mode takes it away.
        // - WebKit connects to the server of a link before the app can refuse the link. It also reads no
        //   rules after a server sends some requests to a different address. So a connection that the page
        //   may not have goes to a proxy where nothing answers. A page without the internet can then only
        //   open an empty connection to a number of this device or of a cable next to it.
        configuration.defaultWebpagePreferences.isLockdownModeEnabled = true
        var nothing = ProxyConfiguration(socksv5Proxy: .hostPort(host: .ipv4(.loopback), port: 1))
        if hasInternet {
            nothing.matchDomains = HTMLPageRules.networkAtHome
        }
        let store = WKWebsiteDataStore.nonPersistent()
        store.proxyConfigurations = [nothing]
        configuration.websiteDataStore = store
        configuration.userContentController.add(rules)
        let loader = PageLoader(text: text, address: address, folder: folder, hasInternet: hasInternet)
        context.coordinator.loader = loader
        configuration.setURLSchemeHandler(loader, forURLScheme: PageFile.scheme)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.addGestureRecognizer(context.coordinator.touches)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        // The preview of a link would load its page.
        view.allowsLinkPreview = false
        view.pageZoom = scale
        view.load(URLRequest(url: address))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.page = self
        if view.pageZoom != scale {
            view.pageZoom = scale
        }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.loader?.close()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private static let shortestLife = Duration.seconds(10)
        private static let waitWithoutATouch = Duration.seconds(10)

        var page: WebPage
        let touches = TouchWatch()
        var loader: PageLoader?
        private var loadedAt = ContinuousClock.now

        init(page: WebPage) {
            self.page = page
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
                return .cancel
            }
            if scheme == "about" {
                return .allow
            }
            // The page itself and a link inside it. A link to a file next to it does nothing.
            if scheme == PageFile.scheme {
                return action.targetFrame?.isMainFrame == true && PageFile.isThePage(url, at: page.address) ? .allow : .cancel
            }
            if action.navigationType != .linkActivated, let frame = action.targetFrame, !frame.isMainFrame {
                return page.hasInternet || scheme == "data" || scheme == "blob" ? .allow : .cancel
            }
            if page.hasInternet, let frame = action.targetFrame, !frame.isMainFrame, Self.isTheSamePage(url, frame.request.url) {
                return .allow
            }
            // The name of a user in an address, as in "https://bank.com@other.com", only hides where the
            // link goes.
            if action.navigationType == .linkActivated, url.user == nil, url.password == nil,
               case .open(let link) = TerminalLink(url.absoluteString, permittedSchemes: []), mayAsk() {
                page.openLink(link)
            }
            return .cancel
        }

        // A script can press a link again and again. So one touch gives one question. The Return key and
        // VoiceOver press a link without a touch. That works when no question was there for a while.
        private func mayAsk() -> Bool {
            touches.takeLastTouch() || (page.lastQuestionClosedAt ?? loadedAt).duration(to: .now) > Self.waitWithoutATouch
        }

        private static func isTheSamePage(_ url: URL, _ other: URL?) -> Bool {
            func withoutThePlace(_ url: URL?) -> Substring? {
                url?.absoluteString.prefix { $0 != "#" }
            }
            return url.fragment != nil && withoutThePlace(url) == withoutThePlace(other)
        }

        // The page gets no file and no photo of this device.
        func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
            nil
        }

        func webView(_ view: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
            .deny
        }

        func webView(_ view: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo) async -> WKPermissionDecision {
            .deny
        }

        // iOS also ends the process of a page while Portal is in the background. A page that ends its
        // process again and again would come back forever.
        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            guard loadedAt.duration(to: .now) > Self.shortestLife else {
                page.fail()
                return
            }
            loadedAt = .now
            view.load(URLRequest(url: page.address))
        }
    }
}

// Knows if the user touched the page a moment ago. It takes no touch away from the page.
private final class TouchWatch: UIGestureRecognizer {
    private static let longestWait = Duration.seconds(1)

    private var endedAt: ContinuousClock.Instant?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    // True one time for each touch.
    func takeLastTouch() -> Bool {
        defer { endedAt = nil }
        return endedAt.map { $0.duration(to: .now) < Self.longestWait } ?? false
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        endedAt = .now
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
        false
    }
}
