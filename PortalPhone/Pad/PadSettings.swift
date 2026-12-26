import SwiftUI

// The screen Settings of the drawing "Settings · iPad": the groups of the iPhone in two columns. A
// row opens its page as a sheet. An upright iPad has one column.
struct PadSettings: View {
    private static let widthForTwoColumns: CGFloat = 640

    #if DEBUG
    @Environment(PhoneModel.self) private var model
    #endif
    @State private var page: SettingsPage?
    @State private var width: CGFloat = 0

    var body: some View {
        let isNarrow = width < Self.widthForTwoColumns
        let columns = isNarrow ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 24))

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PadTitle(title: "Settings")
                columns {
                    TerminalSettings { page = $0 }
                    OtherSettings()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .padding(.leading, isNarrow ? 28 : 36)
            .padding(.trailing, isNarrow ? 20 : 28)
            .padding(.bottom, 32)
        }
        .environment(\.cardFill, Palette.groupBackground)
        .onGeometryChange(for: CGFloat.self) { screen in
            screen.size.width
        } action: { newWidth in
            width = newWidth
        }
        .sheet(item: $page) { page in
            PadSettingsSheet(page: page)
        }
        #if DEBUG
        .task {
            page = SettingsPage.ofTheLaunchArguments(in: model)
        }
        #endif
    }
}

private struct PadSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let page: SettingsPage

    private var height: CGFloat {
        switch page {
        case .colorsAndFont: 555
        case .textSize: 250
        case .orientation: 290
        case .keys: 800
        }
    }

    var body: some View {
        NavigationStack {
            page.screen
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .environment(\.settingsPageIsASheet, true)
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: height))
    }
}

extension EnvironmentValues {
    // True for a page of the settings that shows as a sheet of the iPad. Its title is in the bar.
    @Entry var settingsPageIsASheet = false
}
