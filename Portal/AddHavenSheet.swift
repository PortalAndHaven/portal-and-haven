import AppKit
import HavenClient
import HavenCore
import HavenWire
import Observation
import SwiftUI

// The way of the sheet "Add a Haven" from the code of 6 numbers to a paired Haven. The search for
// the Haven and the exchange with the code are here. The pairing of a new device after it is the
// pairing of `PairedHavens`, as on the iPhone.
@Observable
final class AddHavenModel {
    enum Stage: Equatable {
        case code
        // Portal looks for the Haven, does the exchange and starts the pairing.
        case searching
        case wrongCode
        case noHaven
        case tooManyWrongCodes
        case noLocalNetwork
        // Haven took the code. The user must confirm this Mac in Haven.
        case confirm(haven: String, checkNumber: CheckNumber?, isShared: Bool = false)
        case done(haven: String, isShared: Bool = false)

        #if DEBUG
        init?(debugName: String) {
            switch debugName {
            case "code": self = .code
            case "wrong-code": self = .wrongCode
            case "no-haven": self = .noHaven
            case "too-many": self = .tooManyWrongCodes
            case "no-local-network": self = .noLocalNetwork
            case "confirm": self = .confirm(haven: "MacBook Pro", checkNumber: CheckNumber(rawValue: "48219375"))
            case "confirm-older": self = .confirm(haven: "MacBook Pro", checkNumber: nil)
            case "confirm-shared": self = .confirm(haven: "MacBook Pro", checkNumber: CheckNumber(rawValue: "48219375"), isShared: true)
            case "done": self = .done(haven: "MacBook Pro")
            case "done-shared": self = .done(haven: "MacBook Pro", isShared: true)
            default: return nil
            }
        }
        #endif
    }

    static let digitCount = 6

    private(set) var stage = Stage.code
    var digits = "" {
        didSet {
            let cleaned = String(digits.filter { $0.isASCII && $0.isNumber }.prefix(AddHavenModel.digitCount))
            if cleaned != digits {
                digits = cleaned
                return
            }
            // A new code after a refusal starts without the red boxes.
            if stage == .wrongCode || stage == .noHaven, digits != oldValue {
                stage = .code
            }
        }
    }

    @ObservationIgnored private let paired: PairedHavens
    @ObservationIgnored private var tries = CodeTries()
    // One more for each new search. The result of an older search is dropped.
    @ObservationIgnored private var searchNumber = 0
    // The text of the alert "That didn't work" for a result with no state of its own.
    @ObservationIgnored var onProblem: ((String) -> Void)?

    init(paired: PairedHavens) {
        self.paired = paired
        #if DEBUG
        // The digits first: a change of the digits takes a refusal away.
        if let step = DebugLaunch.pairingStep {
            digits = step == .code ? "4829" : step == .noHaven ? "482936" : ""
            stage = step
        }
        #endif
    }

    var canPair: Bool {
        digits.count == AddHavenModel.digitCount && (stage == .code || stage == .wrongCode || stage == .noHaven)
    }

    // The boxes take no more typing while Portal looks, and after the stop.
    var codeIsLocked: Bool {
        switch stage {
        case .code, .wrongCode, .noHaven: false
        default: true
        }
    }

    func pair() {
        guard canPair else {
            return
        }
        searchNumber += 1
        let number = searchNumber
        let code = digits
        let guesses = tries.left
        stage = .searching
        #if DEBUG
        let fixed = DebugLaunch.pairingAddress
        #endif
        // The search waits for the network for up to 10 seconds. So it has a thread of its own.
        Thread.detachNewThread { [weak self] in
            #if DEBUG
            let result = fixed.map { Self.exchange(with: $0, code: code) } ?? Result { try CodePairingSearch().invitation(code: code, mostGuesses: guesses) }
            #else
            let result = Result { try CodePairingSearch().invitation(code: code, mostGuesses: guesses) }
            #endif
            Task { @MainActor in self?.searched(number, result) }
        }
    }

    #if DEBUG
    // A test Haven on this Mac registers no Bonjour service: only the Haven app does. A test
    // gives its address, and Portal does the exchange there with no search.
    private nonisolated static func exchange(with haven: FoundHaven, code: String) -> Result<PairingInvitation, any Error> {
        Result {
            do {
                return try CodePairingRoute.invitation(address: haven.address, port: haven.port, code: code)
            } catch CodePairingRouteError.notReachable {
                throw CodePairingSearchError.noHaven
            } catch CodePairingRouteError.havenIsTooOld {
                throw CodePairingSearchError.havenIsTooOld
            } catch {
                throw CodePairingSearchError.wrongCode(guesses: 1)
            }
        }
    }
    #endif

    private func searched(_ number: Int, _ result: Result<PairingInvitation, any Error>) {
        guard number == searchNumber, stage == .searching else {
            return
        }
        switch result {
        case .success(let invitation):
            paired.pair(with: invitation)
            follow(number)
        case .failure(CodePairingSearchError.wrongCode(let guesses)):
            tries.wrongCode(guesses: guesses)
            // The user types the code again from the start. The digits go first, because a change of the
            // digits takes a refusal away.
            digits = ""
            stage = tries.isStopped ? .tooManyWrongCodes : .wrongCode
        case .failure(CodePairingSearchError.notAllowed):
            stage = .noLocalNetwork
        case .failure(CodePairingSearchError.havenIsTooOld):
            onProblem?("The other Mac has an older version of Haven. Update Haven there to version 0.9.5 or later, then try again.")
        case .failure:
            stage = .noHaven
        }
    }

    // The sheet closes when Portal locks, and a new sheet opens after the unlock. The pairing continued in
    // that time, so the new sheet shows its step or its result.
    func followThePairingThatRuns() {
        guard stage == .code, paired.pairing != nil else {
            return
        }
        searchNumber += 1
        stage = .searching
        follow(searchNumber)
    }

    // The steps of the pairing of a new device, until its end.
    private func follow(_ number: Int) {
        guard number == searchNumber else {
            return
        }
        withObservationTracking {
            _ = paired.pairing
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.pairingChanged(number)
            }
        }
        pairingChanged(number, following: false)
    }

    private func pairingChanged(_ number: Int, following: Bool = true) {
        guard number == searchNumber else {
            return
        }
        switch paired.pairing {
        case .connects, .asksTheUser, nil:
            break
        case .waitsForTheMac(let haven, let checkNumber, let isShared):
            stage = .confirm(haven: haven, checkNumber: checkNumber, isShared: isShared)
        case .done(let haven):
            stage = .done(haven: haven.name, isShared: haven.isOfAnotherPerson)
            return
        case .failed(let failure):
            onProblem?(Self.text(of: failure))
            return
        }
        if following {
            follow(number)
        }
    }

    // A result with no drawing of its own gets the alert "That didn't work". Each text is a text
    // that Portal has already.
    private static func text(of failure: PairingFailure) -> String {
        switch failure {
        case .notConfirmed(_, let reason, _): reason
        case .connectionClosed(_, isShared: true): SharingTexts.connectionClosed
        case .isTheHavenOfTheUser(let haven): SharingTexts.codeIsForSomebodyElse(haven: haven, device: "Mac")
        case .other(let reason): reason
        default: "Something went wrong while pairing. Try again."
        }
    }

    // "Cancel", "Close" and "Done". After "Cancel" Haven can still have this Mac in its list:
    // the user confirmed it at the other Mac in the same moment. That entry gives nothing.
    func close() {
        searchNumber += 1
        paired.closePairing()
    }
}

// The sheet "Add a Haven" of the drawings "Pair · Mac · ...".
struct AddHavenSheet: View {
    private static let settingsLink = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")

    @Environment(\.dismiss) private var dismiss
    @State private var model: AddHavenModel

    init(mac: MacModel) {
        let model = AddHavenModel(paired: mac.paired)
        model.onProblem = { [mac, weak model] text in
            model?.close()
            mac.addsAHaven = false
            mac.local.problem = text
        }
        _model = State(initialValue: model)
    }

    var body: some View {
        content(model)
            .frame(width: 440)
            .designTextColors()
            .onAppear {
                model.followThePairingThatRuns()
            }
    }

    @ViewBuilder private func content(_ model: AddHavenModel) -> some View {
        switch model.stage {
        case .confirm(let haven, let checkNumber, let isShared):
            ConfirmStage(haven: haven, checkNumber: checkNumber, isShared: isShared) { close() }
        case .done(let haven, let isShared):
            DoneStage(haven: haven, isShared: isShared) { close() }
        case .noLocalNetwork:
            NoLocalNetworkStage {
                close()
            } openSettings: {
                if let link = Self.settingsLink {
                    NSWorkspace.shared.open(link)
                }
            }
        default:
            CodeStage(model: model) { close() }
        }
    }

    private func close() {
        model.close()
        dismiss()
    }
}

private struct SheetTitle: View {
    var body: some View {
        Text("Add a Haven")
            .font(.system(size: 15, weight: .semibold))
    }
}

private struct SheetText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineHeight(.multiple(factor: 1.35))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CodeStage: View {
    @Bindable var model: AddHavenModel
    let cancel: () -> Void
    @FocusState private var hasTheKeyboard: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTitle()
            SheetText(text: "This Mac must be on the same network as the other Mac. On the other Mac, click the Haven icon in the menu bar. Choose Add a device. Then type the code that Haven shows.")

            codeBoxes
                .padding(.top, 6)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity)
                .opacity(model.stage == .tooManyWrongCodes ? 0.35 : 1)

            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.redText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Spacer()
                if model.stage == .tooManyWrongCodes {
                    Button("Close", action: cancel)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(PortalButtonStyle(kind: .main))
                } else {
                    if model.stage == .searching {
                        Spinner(size: 16)
                            .foregroundStyle(Palette.secondaryLabel)
                    }
                    Button("Cancel", action: cancel)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(PortalButtonStyle())
                    Button("Pair") { model.pair() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(PortalButtonStyle(kind: .main))
                        .disabled(!model.canPair)
                }
            }
            .padding(.top, 6)
        }
        .padding(20)
        .onAppear {
            hasTheKeyboard = true
        }
        // The field loses the keyboard while Portal looks for the Haven, because it is locked then. It
        // can take the keyboard again only after this change is on the screen.
        .onChange(of: model.codeIsLocked) { _, isLocked in
            if !isLocked {
                Task { hasTheKeyboard = true }
            }
        }
    }

    private var error: String? {
        switch model.stage {
        case .wrongCode: "That code isn't correct. Check the code in Haven and type it again."
        case .noHaven: "Couldn't find a Haven on this network. Check that Add a device is open in Haven on the other Mac and that both Macs are on the same network."
        case .tooManyWrongCodes: "You typed a wrong code three times. For your safety, Portal stopped pairing. To try again, choose Add a Haven again."
        default: nil
        }
    }

    // Six boxes in two groups of three, as Haven shows the code. One text field below them takes
    // the keys and a paste. The boxes only show its digits.
    private var codeBoxes: some View {
        let digits = Array(model.digits)
        let isWrong = model.stage == .wrongCode || model.stage == .tooManyWrongCodes
        return ZStack {
            TextField("", text: $model.digits)
                .textFieldStyle(.plain)
                .focused($hasTheKeyboard)
                .disabled(model.codeIsLocked)
                .opacity(0.011)
                .frame(width: 1, height: 1)
                .accessibilityLabel("6-digit code")
                .onSubmit { model.pair() }

            HStack(spacing: 8) {
                ForEach(0..<AddHavenModel.digitCount, id: \.self) { index in
                    if index == AddHavenModel.digitCount / 2 {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Palette.tertiaryLabel)
                            .frame(width: 10, height: 2)
                    }
                    CodeBox(
                        digit: index < digits.count ? String(digits[index]) : nil,
                        isNext: hasTheKeyboard && !model.codeIsLocked && index == min(digits.count, AddHavenModel.digitCount - 1) && digits.count < AddHavenModel.digitCount,
                        isWrong: isWrong
                    )
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                hasTheKeyboard = true
            }
            .accessibilityHidden(true)
        }
    }
}

private struct CodeBox: View {
    let digit: String?
    let isNext: Bool
    let isWrong: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Palette.controlBackground)
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(isWrong ? Palette.red : isNext ? Palette.accent : Palette.controlBorder, lineWidth: isNext || isWrong ? 2 : 1)
            if let digit {
                Text(digit)
                    .font(.system(size: 24, weight: .semibold))
            } else if isNext {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Palette.accent)
                    .frame(width: 2, height: 24)
            }
        }
        .frame(width: 46, height: 54)
    }
}

private struct ConfirmStage: View {
    let haven: String
    let checkNumber: CheckNumber?
    let isShared: Bool
    let cancel: () -> Void

    // Each Haven that shares a session shows the number.
    private var text: String {
        guard !isShared else {
            return SharingTexts.compareTheNumber
        }
        return checkNumber == nil
            ? "Haven on \(haven) now shows this Mac's name. To finish, click Confirm there."
            : "Haven on \(haven) now shows this Mac's name and this number. If the number is the same, click Confirm there."
    }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    AppIconImage(name: "PortalIcon", size: 48)
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(Palette.tertiaryLabel)
                                .frame(width: 5, height: 5)
                        }
                    }
                    AppIconImage(name: "HavenIcon", size: 48)
                }
                Text(isShared ? SharingTexts.compareTitle : "Confirm this Mac in Haven")
                    .font(.system(size: 15, weight: .semibold))
                SheetText(text: text)
                    .multilineTextAlignment(.center)
                if let checkNumber {
                    CheckNumberBox(number: checkNumber)
                }
                HStack(spacing: 8) {
                    Spinner(size: 16)
                        .foregroundStyle(Palette.secondaryLabel)
                    Text(isShared ? SharingTexts.waitsForThem : "Waiting for you to confirm on \(haven)…")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)

            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PortalButtonStyle())
            }
            .padding(.top, 6)
        }
        .padding(20)
    }
}

private struct DoneStage: View {
    let haven: String
    let isShared: Bool
    let done: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 10) {
                Icon(.check, size: 25)
                    .foregroundStyle(Palette.greenText)
                    .frame(width: 52, height: 52)
                    .background(Palette.greenFill, in: Circle())
                Text(isShared ? SharingTexts.pairedTitle : "This Mac is paired with \(haven)")
                    .font(.system(size: 15, weight: .semibold))
                SheetText(text: isShared ? SharingTexts.paired(with: haven) : "You can now open the sessions on \(haven) from this Mac.")
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)

            HStack {
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PortalButtonStyle(kind: .main))
            }
            .padding(.top, 6)
        }
        .padding(20)
    }
}

private struct NoLocalNetworkStage: View {
    let cancel: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTitle()
            VStack(alignment: .leading, spacing: 6) {
                Text("Local Network access is off for Portal")
                    .font(.system(size: 13, weight: .semibold))
                SheetText(text: "Portal only uses your home network to find and connect to Haven on your other Macs. To allow it, turn on Portal in System Settings > Privacy & Security > Local Network.")
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PortalButtonStyle())
                Button("Open Local Network Settings", action: openSettings)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PortalButtonStyle(kind: .main))
            }
            .padding(.top, 6)
        }
        .padding(20)
    }
}

// An app icon as the drawings show it: the image of the app with its round corners.
struct AppIconImage: View {
    let name: String
    let size: CGFloat

    var body: some View {
        Image(name)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(Palette.separator))
            .accessibilityHidden(true)
    }
}
