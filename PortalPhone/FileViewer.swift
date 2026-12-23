import HavenClient
import QuickLook
import SwiftUI
import UIKit

// A file of the Mac with Haven that the user opened in a session, with the line of its path.
struct ShownFile: Identifiable {
    let file: OpenedFile
    let line: Int?

    var id: UUID { file.id }
}

// The screens "Session · iPhone · File · Image", "· Text", "· Markdown", "· Table" and "· JSON". The
// file is a copy, and it goes away with this screen.
struct FileViewer: View {
    private enum Mode: String, CaseIterable {
        case preview = "Preview"
        case text = "Text"
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneSettings.self) private var settings
    let shown: ShownFile
    // Nil while Portal reads the file.
    @State private var content: Content?
    @State private var mode = Mode.preview
    @State private var find = FileFind()

    fileprivate enum Content {
        case text(ShownText, FilePreview?)
        case image(UIImage)
        // An SVG.
        case drawing(Data)
        // The parts of iOS for a document, a sound and a video.
        case quickLook
        case unknown
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
                .ignoresSafeArea(edges: .horizontal)
            if case .text(_, .some) = content {
                PhoneSegments(
                    name: "Form of the file",
                    options: Mode.allCases.map(\.rawValue),
                    selection: Binding(get: { mode.rawValue }, set: { mode = Mode(rawValue: $0) ?? .preview }),
                    isLarge: false
                )
                .frame(width: 200)
                .frame(height: 46)
            }
            area
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.windowBackground)
        .designTextColors()
        .tint(Palette.accent)
        .task {
            // A path with a line asks for a place in the text.
            if shown.line != nil {
                mode = .text
            }
            #if DEBUG
            if DebugLaunch.showsTheTextOfTheFile {
                mode = .text
            }
            #endif
            content = await Content.read(shown)
        }
        .onDisappear {
            shown.file.remove()
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                BarIcon(icon: .x)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
            VStack(spacing: 2) {
                Text(shown.file.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.label)
                    // The end of a name tells the kind of the file.
                    .truncationMode(.middle)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            ShareLink(item: shown.file.url) {
                BarIcon(icon: .share)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
            if case .text(let text, let preview) = content {
                menu(for: text, showsThePreview: preview != nil && mode == .preview)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    private var detail: String {
        let size = shown.file.size.asFileSize
        guard case .text(_, .table(let table)) = content else {
            return size
        }
        return "\(size) · \(table.rows.count.formatted()) \(table.rows.count == 1 ? "row" : "rows")"
    }

    private func menu(for text: ShownText, showsThePreview: Bool) -> some View {
        Menu {
            Button {
                // Only the text has a search. It opens when the text is on the screen.
                mode = .text
                find.open()
            } label: {
                Label("Find", icon: .search, size: 19)
            }
            if !showsThePreview {
                @Bindable var settings = settings
                Toggle(isOn: $settings.wrapsFileLines) {
                    Label("Wrap lines", icon: .textWrap, size: 19)
                }
            }
            TextSizeMenu(canChange: settings.canChangeFileTextSize, change: settings.changeFileTextSize)
            Button {
                UIPasteboard.general.string = text.original
            } label: {
                Label("Copy all", icon: .copy, size: 19)
            }
        } label: {
            // A menu takes only the taps on its label, without the room that `BarIcon` adds.
            BarIcon(icon: .ellipsis)
                .padding(8)
                .contentShape(Rectangle())
        }
        .padding(-8)
        .tint(.primary)
        .accessibilityLabel("More")
    }

    @ViewBuilder private var area: some View {
        switch content {
        case .text(let text, let preview):
            if let preview, mode == .preview {
                FilePreviewView(preview: preview, scale: Double(settings.fileTextSize) / Double(PhoneSettings.standardTextSize))
                    .ignoresSafeArea(edges: .bottom)
            } else {
                FileTextView(text: text, textSize: settings.fileTextSize, wrapsLines: settings.wrapsFileLines, find: find)
                    .ignoresSafeArea(edges: .bottom)
            }
        case .image(let image):
            ZoomingImage(image: image, name: shown.file.name)
                .background(Palette.listBackground)
                .ignoresSafeArea(edges: .bottom)
        case .drawing(let drawing):
            DrawingView(drawing: drawing)
                .background(Palette.listBackground)
                .ignoresSafeArea(edges: .bottom)
        case .quickLook:
            QuickLookView(url: shown.file.url)
                .ignoresSafeArea(edges: .bottom)
        case .unknown:
            VStack(spacing: 14) {
                Icon(.file, size: 44)
                    .foregroundStyle(Palette.tertiaryLabel)
                Text("Portal can't show this kind of file, but you can still share it.")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.secondaryLabel)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
        case nil:
            Spinner(size: 20)
        }
    }
}

// A button of 34 points, as in the drawing. A finger needs more room.
private struct BarIcon: View {
    let icon: ImageResource

    var body: some View {
        Icon(icon, size: 18)
            .foregroundStyle(Palette.label)
            .frame(width: 34, height: 34)
            .background(Palette.neutralFill, in: Circle())
            .contentShape(Rectangle().inset(by: -8))
    }
}

private struct FilePreviewView: View {
    let preview: FilePreview
    let scale: Double

    var body: some View {
        switch preview {
        case .markdown(let page): MarkdownPageView(page: page, scale: scale)
        case .table(let table): DelimitedTableView(table: table, scale: scale)
        case .json(let tree): JSONTreeView(tree: tree, scale: scale)
        }
    }
}

extension FileViewer.Content {
    static func read(_ shown: ShownFile) async -> Self {
        let url = shown.file.url
        let line = shown.line
        // Away from the main thread: a large file takes some time.
        let content = await Task.detached(priority: .userInitiated) { () -> Self in
            switch FileContent(of: url) {
            // The user wants to see the drawing, and not the numbers in it.
            case .text(let text) where FileText.isASVG(text):
                return .drawing(Data(text.utf8))
            case .text(let text):
                let name = url.lastPathComponent
                return .text(ShownText(text, fileName: name, line: line), FilePreview(of: text, fileName: name))
            case .image:
                return FileImage.load(url).map { .image(UIImage(cgImage: $0)) } ?? .unknown
            case .other:
                return .quickLook
            }
        }.value
        guard case .quickLook = content else {
            return content
        }
        return QLPreviewController.canPreview(url as NSURL) ? .quickLook : .unknown
    }
}
