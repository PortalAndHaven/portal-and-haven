#if os(macOS)
import AppKit
import HavenCore
import Sparkle
import SwiftUI

// With "Install updates automatically" on, Sparkle downloads an update with no window and installs
// it only when the app quits. Haven lives in the menu bar and Portal stays there without its
// window, so a user seldom quits them. So the app asks for a restart as soon as the update is
// ready, and again after one hour when the user chooses "Not now". Nexus does the same.
//
// The question is the drawing "Update ready" of Haven and "Update ready · Mac" of Portal.
final class UpdateReadyQuestion: NSObject, SPUUpdaterDelegate {
    // What the question needs from its app.
    struct Host {
        let app: AppUpdates.UpdatedApp
        let appName: String
        let icon: () -> AnyView
    }

    var host: Host?

    private var install: (() -> Void)?
    private var version = ""
    // The user can turn off the switch while an update waits. Then the question does not come.
    private var installsAutomatically: () -> Bool = { true }
    private var reminder: Timer?
    private var window: NSWindow?

    // Sparkle calls this after it downloaded an update by itself. The answer "true" means that the
    // app says when the update installs. Sparkle still installs it when the app quits.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        install = immediateInstallHandler
        version = item.displayVersionString
        installsAutomatically = { [weak updater] in
            updater?.automaticallyDownloadsUpdates ?? false
        }

        DispatchQueue.main.async { [weak self] in
            self?.ask()
        }

        return true
    }

    func ask() {
        reminder?.invalidate()
        reminder = nil

        guard install != nil, let host, window == nil else {
            return
        }
        guard AppUpdates.asksAboutADownloadedUpdate(installsAutomatically: installsAutomatically()) else {
            return
        }

        let question = AppUpdates.readyQuestion(for: host.app, appName: host.appName, version: version)
        let view = UpdateReadyView(
            question: question,
            icon: host.icon(),
            install: { [weak self] in self?.answer(installsNow: true) },
            later: { [weak self] in self?.answer(installsNow: false) }
        )

        let panel = UpdateReadyPanel(title: question.title, content: view) { [weak self] in
            self?.answer(installsNow: false)
        }
        window = panel

        // macOS does not bring an app to the front by itself, so the question floats above the
        // windows of other apps.
        NSApplication.shared.activate()
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    private func answer(installsNow: Bool) {
        window?.close()
        window = nil

        if installsNow {
            install?()
            return
        }

        reminder = Timer.scheduledTimer(withTimeInterval: AppUpdates.timeUntilTheQuestionComesAgain, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.ask()
            }
        }
    }

    #if DEBUG
    func preview(version: String) {
        self.version = version
        install = {}
        installsAutomatically = { true }
        ask()
    }
    #endif
}

// A window with no title bar: the drawing shows only the round box of the question. Such a
// window takes no key by itself, and the two buttons need the keys Return and Escape.
private final class UpdateReadyPanel: NSPanel {
    private let cancel: () -> Void

    init(title: String, content: some View, cancel: @escaping () -> Void) {
        self.cancel = cancel
        let host = NSHostingView(rootView: content)
        super.init(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)

        self.title = title
        contentView = host
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        // A panel hides when its app is not the app in front. macOS does not always bring the
        // app to the front, and the question must stay in view.
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool {
        true
    }

    override func cancelOperation(_ sender: Any?) {
        cancel()
    }
}

private struct UpdateReadyView: View {
    let question: AppUpdates.ReadyQuestion
    let icon: AnyView
    let install: () -> Void
    let later: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            icon

            Text(question.title)
                .font(.system(size: 13, weight: .bold))
                .frame(height: 16)
                .accessibilityAddTraits(.isHeader)

            Text(question.message)
                .font(.system(size: 11))
                .designLineHeight()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button(question.whatsNew) {
                if let page = question.releaseNotes {
                    NSWorkspace.shared.open(page)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.accent)
            .frame(height: 13)

            VStack(spacing: 8) {
                Button("Restart and install", action: install)
                    .buttonStyle(UpdateReadyButtonStyle(isTheMainButton: true))
                    .keyboardShortcut(.defaultAction)

                Button("Not now", action: later)
                    .buttonStyle(UpdateReadyButtonStyle(isTheMainButton: false))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 6)
        }
        .foregroundStyle(Palette.label)
        .padding(EdgeInsets(top: 24, leading: 20, bottom: 20, trailing: 20))
        .frame(width: 320)
        .background(Palette.windowBackground, in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22).strokeBorder(Palette.separator)
        }
    }
}

// The two buttons of the drawing: each one as wide as the question, the purple one above the
// white one with a border.
private struct UpdateReadyButtonStyle: ButtonStyle {
    let isTheMainButton: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isTheMainButton ? .medium : .regular))
            .foregroundStyle(isTheMainButton ? Color.white : Palette.label)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(isTheMainButton ? Palette.primaryButton : Palette.controlBackground, in: .rect(cornerRadius: 7))
            .overlay {
                if !isTheMainButton {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.controlBorder)
                }
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect(cornerRadius: 7))
    }
}
#endif
