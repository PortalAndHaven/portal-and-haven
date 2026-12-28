import Foundation
import HavenCore
import Sentry

// Crash reports of the Haven app, of havend and of Portal. The SDK of Sentry writes a crash to
// disk and sends it at the next start. Only crashes: no other errors, no hangs, no sessions, no
// performance data and no breadcrumbs. The SDK does not read memory near a crash. The
// organization in Sentry stores no IP address and no location. Before a report goes, the name of
// the home folder and each name of `PrivateNames` leave its texts. See "Crash reports" in
// `docs/haven-design.md`.
public enum CrashReports {
    public static let dsn = "https://84410b46226b1759be9811c5ffd14de1@o4512627763642368.ingest.de.sentry.io/4512627779502160"

    // The switch "Send crash reports" in the defaults of an app.
    public static let setting = "sendsCrashReports"

    // A dev build sends crashes only with this setting on, for a check of the reports.
    public static let debugSetting = "sendsDebugCrashReports"

    // A dev build with this setting also writes each report to this folder at the moment before
    // the report goes, for a check of its content.
    public static let debugCopySetting = "crashReportCopyFolder"

    // A dev build with this setting on sends no report. It only writes the copy.
    public static let debugKeepSetting = "keepsCrashReportsHere"

    public enum App: String, Sendable {
        case haven
        case portalForMac = "portal-mac"
        case portalForIPhone = "portal-iphone"

        // The switch before the user changed it. It is on in each app, as in Nexus.
        public var sendsAtFirst: Bool {
            true
        }
    }

    static let names = PrivateNames()

    public static func isOn(for app: App, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: setting) as? Bool ?? app.sendsAtFirst
    }

    // The names of the sessions, the projects, the groups, the Havens and the devices that this
    // process knows. `source` is the part of the process that gives them, such as one Haven.
    public static func remember(names: Set<String>, from source: String = "") {
        Self.names.remember(names, from: source)
    }

    // Only an installed app sends by itself. A build of the source sends on request.
    static func sends(isOn: Bool, variant: HavenVariant, debugSettingIsOn: Bool) -> Bool {
        isOn && (variant == .release || debugSettingIsOn)
    }

    // process is "app" or "havend". A second call with the switch off stops the SDK. Sentry
    // installs its crash handler at once only on the main thread. `defaults` are the defaults of
    // the app, also for havend.
    @MainActor
    public static func apply(app: App, process: String, isOn: Bool, defaults: UserDefaults = .standard) {
        guard sends(isOn: isOn, variant: .current, debugSettingIsOn: defaults.bool(forKey: debugSetting)) else {
            if SentrySDK.isEnabled {
                SentrySDK.close()
            }
            // With the switch off, a report that waits on disk must not go at a later time.
            if !isOn {
                names.stopUsingTheFile()
                removeStoredReports(in: cacheFolder())
            }
            return
        }

        guard !SentrySDK.isEnabled else {
            return
        }

        let folder = cacheFolder()
        names.use(folder.appending(path: "private-names.json", directoryHint: .notDirectory))
        let isDevBuild = HavenVariant.current == .dev
        let copyFolder = isDevBuild ? defaults.string(forKey: debugCopySetting) : nil
        let keepsReports = isDevBuild && defaults.bool(forKey: debugKeepSetting)

        start { options in
            configure(options, app: app, process: process, cacheFolder: folder, copyFolder: copyFolder, keepsReports: keepsReports)
        }
    }

    #if os(macOS)
    // The call for havend, on its main thread. The debug settings of havend are in the defaults of
    // the Haven app. A havend with a home folder of its own is a havend of a test, and it sends
    // nothing.
    public static func applyInHavend(isOn: Bool, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard HavenVariable.ofATest(HavenVariable.home, in: environment) == nil else {
            return
        }
        MainActor.assumeIsolated {
            apply(app: .haven, process: "havend", isOn: isOn, defaults: UserDefaults(suiteName: HavenIdentifiers.haven) ?? .standard)
        }
    }

    // A debug build of havend with this setting in the defaults of the Haven app stops one time
    // with a crash, for a check of the crash reports. The message of the crash has the value of
    // the setting, and the value counts as a name of this run. The state of Haven does not have
    // that name. So the next start can only know it from the file of the names.
    public static let debugCrashNameSetting = "crashesWithThisNameForACheck"

    // The call for havend, with the names of its state.
    public static func rememberInHavend(names: Set<String>, environment: [String: String] = ProcessInfo.processInfo.environment) {
        #if DEBUG
        let defaults = UserDefaults(suiteName: HavenIdentifiers.haven)
        if SentrySDK.isEnabled, HavenVariable.ofATest(HavenVariable.home, in: environment) == nil,
           let name = defaults?.string(forKey: debugCrashNameSetting), !name.isEmpty {
            // The setting goes first. With it, the next start would stop again.
            defaults?.removeObject(forKey: debugCrashNameSetting)
            CFPreferencesAppSynchronize(HavenIdentifiers.haven as CFString)
            remember(names: names.union([name]))
            fatalError("Test crash of \(name)")
        }
        #endif
        remember(names: names)
    }
    #endif

    // On a Mac, the exception ports go back after the start, and no program starts in between.
    // See `ExceptionPorts`. An iPhone starts no programs.
    private static func start(_ configure: @escaping (Options) -> Void) {
        #if os(macOS)
        ProcessStarts.withLock {
            let portsBeforeSentry = ExceptionPorts.current()
            SentrySDK.start(configureOptions: configure)
            portsBeforeSentry.restore()
        }
        #else
        SentrySDK.start(configureOptions: configure)
        #endif
    }

    private static func configure(_ options: Options, app: App, process: String, cacheFolder: URL, copyFolder: String?, keepsReports: Bool) {
        let home = NSHomeDirectory()

        options.dsn = dsn
        // The Haven app and havend each have a bundle id, so each has a folder of its own.
        options.cacheDirectoryPath = cacheFolder.path(percentEncoded: false)
        options.releaseName = releaseName(of: app, info: Bundle.main.infoDictionary ?? [:])
        options.environment = HavenVariant.current == .dev ? "development" : "production"
        // A dev build sends only for a check of the reports. Its log then shows what the SDK does.
        options.debug = HavenVariant.current == .dev
        options.sendDefaultPii = false
        options.enableCrashHandler = true
        options.enableMemoryIntrospection = false
        options.enableAutoSessionTracking = false
        options.enableAppHangTracking = false
        options.enableWatchdogTerminationTracking = false
        options.enableScopePersistence = false
        options.enableMetricKit = false
        options.enableAutoPerformanceTracing = false
        options.enableNetworkTracking = false
        options.enableNetworkBreadcrumbs = false
        options.enableCaptureFailedRequests = false
        options.enableAutoBreadcrumbTracking = false
        options.enableFileIOTracing = false
        options.enableDataSwizzling = false
        options.enableFileManagerSwizzling = false
        options.enableCoreDataTracing = false
        options.enableSwizzling = false
        options.enableLogs = false
        options.beforeSendLog = { _ in nil }
        options.enableMetrics = false
        options.beforeSendMetric = { _ in nil }
        options.sendClientReports = false
        options.maxBreadcrumbs = 0
        options.tracesSampleRate = nil
        #if os(iOS)
        options.enableUIViewControllerTracing = false
        options.enableUserInteractionTracing = false
        options.enablePreWarmedAppStartTracing = false
        options.attachScreenshot = false
        options.attachViewHierarchy = false
        options.sessionReplay.sessionSampleRate = 0
        options.sessionReplay.onErrorSampleRate = 0
        #endif
        options.initialScope = { scope in
            scope.setTag(value: app.rawValue, key: "app")
            scope.setTag(value: process, key: "process")
            return scope
        }
        options.beforeSend = { event in
            guard let report = anonymized(event, home: home, names: names.removal) else {
                return nil
            }
            if let copyFolder {
                copy(report, to: copyFolder)
            }
            return keepsReports ? nil : report
        }
    }

    // "haven@1.0.0+120": the three apps send to one project, so the release names the app.
    static func releaseName(of app: App, info: [String: Any]) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "0"
        let build = info["CFBundleVersion"] as? String ?? "0"
        return "\(app.rawValue)@\(version)+\(build)"
    }

    static func cacheFolder() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(filePath: NSTemporaryDirectory())
        let owner = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        return caches.appending(path: "\(owner)/crash-reports", directoryHint: .isDirectory)
    }

    // The folder has only files of the crash reports: the reports that wait, and the names.
    static func removeStoredReports(in folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    // Nil for an event that is no crash. A report holds the place of the crash and the versions of
    // the app and of the system. It holds no name of the user, the device, the home folder, a
    // session, a project, a group or a Haven.
    static func anonymized(_ event: Event, home: String, names: NameRemoval) -> Event? {
        guard event.level == .fatal else {
            return nil
        }

        let path = { (text: String) in anonymized(text, home: home) }
        // The folder of a project is a name with the home folder in it. So the names go first.
        let text = { (text: String) in anonymized(names.removed(from: text), home: home) }

        event.serverName = nil
        event.user = nil
        event.breadcrumbs = nil
        event.request = nil
        event.extra = nil
        event.transaction = nil
        event.modules = nil

        if let formatted = event.message?.formatted {
            event.message = SentryMessage(formatted: text(formatted))
        }

        for exception in event.exceptions ?? [] {
            exception.value = exception.value.map(text)
            exception.mechanism?.desc = exception.mechanism?.desc.map(text)
            exception.mechanism?.data = nil
            anonymize(exception.stacktrace, path)
        }

        for thread in event.threads ?? [] {
            thread.name = thread.name.map(text)
            anonymize(thread.stacktrace, path)
        }

        anonymize(event.stacktrace, path)

        for image in event.debugMeta ?? [] {
            image.codeFile = image.codeFile.map(path)
        }

        event.tags = event.tags?.mapValues(path)
        event.context = event.context?
            .filter { !removedContexts.contains($0.key) }
            .mapValues { values in
                anonymizedValues(values.filter { !removedContextKeys.contains($0.key) }, path)
            }

        return event
    }

    // The language, the region and the time zone of the user.
    static let removedContexts: Set<String> = ["culture"]

    // The name of the device, a hash that stays the same for each device, and the language and the
    // time zone, which show the region of the user.
    static let removedContextKeys: Set<String> = ["name", "device_app_hash", "locale", "timezone"]

    private static func anonymize(_ stacktrace: SentryStacktrace?, _ path: (String) -> String) {
        for frame in stacktrace?.frames ?? [] {
            frame.fileName = frame.fileName.map(path)
            frame.package = frame.package.map(path)
            frame.module = frame.module.map(path)
            frame.function = frame.function.map(path)
            frame.vars = nil
        }
    }

    private static func anonymizedValues(_ values: [String: Any], _ path: (String) -> String) -> [String: Any] {
        values.mapValues { value in
            switch value {
            case let text as String: path(text)
            case let nested as [String: Any]: anonymizedValues(nested, path)
            case let list as [Any]: list.map { ($0 as? String).map(path) ?? $0 }
            default: value
            }
        }
    }

    // Only the path of the home folder goes. The account name alone can also be a part of a bundle
    // id or of a word in the code.
    static func anonymized(_ text: String, home: String) -> String {
        home.count > 1 ? text.replacingOccurrences(of: home, with: "~") : text
    }

    private static func copy(_ event: Event, to folder: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: event.serialize(), options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        let file = URL(filePath: folder, directoryHint: .isDirectory).appending(path: "\(event.eventId.sentryIdString).json", directoryHint: .notDirectory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
