import GhosttyTerminal
import HavenClient
import HavenLink
import SwiftUI
import UIKit

// The screen "Colors and font" of one Haven, as in the drawings "Settings · iPhone · Appearance"
// and "· Two Havens": a preview, the three choices and the text size of this iPhone.
struct ColorsAndFontScreen: View {
    @Environment(PhoneModel.self) private var model
    @Environment(PhoneSettings.self) private var settings
    @Environment(\.settingsPageIsASheet) private var isASheet
    let haven: UUID
    @State private var previewHeight: CGFloat = 75

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var pairedHaven: PairedHaven? {
        model.havens.first { $0.id == haven }
    }

    var body: some View {
        @Bindable var settings = settings
        let name = pairedHaven?.name ?? "Haven"
        let hasMoreHavens = model.ownHavens.count > 1

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    if hasMoreHavens, let pairedHaven {
                        HStack(spacing: 6) {
                            Icon(pairedHaven.icon, size: 14)
                                .foregroundStyle(.secondary)
                            Text(name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 2)
                    }
                    if !isASheet {
                        Text("Colors and font")
                            .font(.system(size: 34, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                    }
                }

                PhoneTerminalPreview(configFile: portal?.engineConfig, textSize: settings.engineTextSize) { height in
                    previewHeight = height
                }
                .id("\(haven)-\(portal?.engineConfigCount ?? 0)-\(settings.textSize)")
                .frame(height: previewHeight)
                .clipShape(.rect(cornerRadius: 14))
                // The background of a theme of Portal can be the color of the screen.
                .overlay {
                    if (portal?.colorsAndFont ?? .fromHaven) != .fromHaven {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.separator)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                GroupLabel(text: "COLORS AND FONT")
                ListCard {
                    ForEach(choices, id: \.self) { choice in
                        if choice != choices.first {
                            RowSeparator()
                        }
                        ChoiceRow(choice: choice, haven: name, isChosen: choice == (portal?.colorsAndFont ?? .fromHaven)) {
                            portal?.changeColorsAndFont(to: choice)
                        }
                    }
                }
                .disabled(portal?.isConnected != true)
                GroupHint(text: hasMoreHavens ? "\(name) stores this setting. It is the same on each device that uses \(name)." : "\(name) stores this setting. It is the same on each device.")

                GroupLabel(text: "TEXT SIZE")
                ListCard {
                    ValueRow(label: "Text size", height: 50, gap: 12) {
                        Text("\(settings.textSize) pt")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                        NumberStepper(name: "Text size", value: $settings.textSize, range: PhoneSettings.textSizes)
                    }
                }
                GroupHint(text: "This setting applies to this \(ThisDevice.name) only.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(Palette.listBackground)
        .navigationTitle(isASheet ? "Colors and font" : "")
        .navigationBarTitleDisplayMode(.inline)
    }

    // A Haven of before the themes of Portal gives no setting. Its Ghostty config is then the
    // only choice.
    private var choices: [ColorsAndFont] {
        portal?.colorsAndFont == nil ? [.fromHaven] : ColorsAndFont.allCases
    }
}

private struct ChoiceRow: View {
    let choice: ColorsAndFont
    let haven: String
    let isChosen: Bool
    let choose: () -> Void

    private var detail: String {
        switch choice {
        case .fromHaven: "The Ghostty config on \(haven)"
        case .portalDark: "A dark theme of Portal"
        case .portalLight: "A light theme of Portal"
        }
    }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name)
                        .font(.system(size: 16))
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChosen {
                    Icon(.check, size: 18)
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

// The preview of the drawing: three lines of a session, drawn by the engine with the config of
// the Haven and the text size of this iPhone. It takes no touch and no keyboard.
private struct PhoneTerminalPreview: UIViewRepresentable {
    let configFile: String?
    let textSize: Float
    let onHeight: (CGFloat) -> Void

    func makeUIView(context: Context) -> PhoneTerminalPreviewHost {
        PhoneTerminalPreviewHost(configFile: configFile, textSize: textSize, onHeight: onHeight)
    }

    func updateUIView(_ host: PhoneTerminalPreviewHost, context: Context) {}
}

final class PhoneTerminalPreviewHost: UIView {
    // The space around the lines, as in the drawing "Settings · iPhone · Appearance". The engine
    // keeps room of about one row below the lines, so the value for the top and the bottom is
    // smaller.
    private static let padding: CGFloat = 14
    private static let paddingAtTheTop: CGFloat = 4
    private static let lineCount: CGFloat = 3
    // The lines of the drawing. The cursor is hidden, and a long line is cut at the right.
    private static let text = "\u{1b}[?25l\u{1b}[?7l~/acme-booking-api % php artisan test\r\n\u{1b}[32mPASS  PaymentRetryTest\u{1b}[0m\r\n\u{1b}[90mTests: 12 passed (31 assertions)\u{1b}[0m"
    // Empties the screen and the lines above it, and puts the cursor at the top.
    private static let clear = "\u{1b}[3J\u{1b}[2J\u{1b}[H"

    private let terminalView = TerminalView(frame: .zero)
    private let session: InMemoryTerminalSession
    private let controller: TerminalController
    private let onHeight: (CGFloat) -> Void
    private struct Grid: Equatable {
        let columns: UInt16
        let rows: UInt16
    }
    private var shownGrid: Grid?

    init(configFile: String?, textSize: Float, onHeight: @escaping (CGFloat) -> Void) {
        self.onHeight = onHeight
        session = InMemoryTerminalSession(write: { _ in }, resize: { _ in })
        // Without a theme of its own, the engine uses the colors of the config file. The space
        // around the lines has the background color of the terminal.
        let noTheme = TerminalTheme(light: TerminalConfiguration(), dark: TerminalConfiguration())
        let padding = TerminalConfiguration {
            $0.withCustom("window-padding-x", "\(Int(Self.padding))")
            $0.withCustom("window-padding-y", "\(Int(Self.paddingAtTheTop))")
        }
        controller = TerminalController(configSource: configFile.map { .file($0) } ?? .none, theme: noTheme, terminalConfiguration: padding)
        super.init(frame: .zero)

        isUserInteractionEnabled = false
        terminalView.delegate = self
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(session), fontSize: textSize)
        terminalView.controller = controller
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        session.receive(Data(Self.text.utf8))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        terminalView.fitToSize()
    }
}

extension PhoneTerminalPreviewHost: TerminalSurfaceGridResizeDelegate {
    // The preview is as high as its three lines with the space around them. A new grid can push
    // the first line off the screen or cut a line at a width of before. So the lines come again
    // at each new grid. The first grid comes before the view has its size.
    func terminalDidResize(_ size: TerminalGridMetrics) {
        guard bounds.width > 0, size.widthPixels > 0 else {
            return
        }
        let scale = CGFloat(size.widthPixels) / bounds.width
        let lineHeight = CGFloat(size.cellHeightPixels) / scale
        guard lineHeight > 0 else {
            return
        }
        // On iOS the engine reports the grid before its terminal has the new size, and the
        // terminal changes on a thread of its own. Lines that come at once still get the old
        // width. A wait of 0.2 seconds was enough in each try in the simulator.
        let grid = Grid(columns: size.columns, rows: size.rows)
        if grid != shownGrid {
            shownGrid = grid
            let session = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                session.receive(Data((Self.clear + Self.text).utf8))
            }
        }
        // The height of the drawing. The engine takes more room around the lines than the padding,
        // so a larger text grows the preview until the engine has three rows.
        let ofTheDrawing = (Self.padding * 2 + lineHeight * Self.lineCount).rounded(.up)
        let height = size.rows >= UInt16(Self.lineCount) ? max(ofTheDrawing, bounds.height) : (bounds.height + (Self.lineCount - CGFloat(size.rows)) * lineHeight).rounded(.up)
        let onHeight = onHeight
        DispatchQueue.main.async {
            onHeight(height)
        }
    }
}
