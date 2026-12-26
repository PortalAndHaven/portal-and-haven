import HavenClient
import HavenLink
import SwiftUI

// The screen Havens of the drawings "Havens · iPad" and "Haven · iPad": the list at the left and the
// chosen Haven at the right. An upright iPad has no room for that, so the Haven is below the list.
struct PadHavens: View {
    private static let widthForTwoColumns: CGFloat = 640

    @Environment(PhoneModel.self) private var model
    @Bindable var navigation: PhoneNavigation
    let addHaven: () -> Void
    @State private var width: CGFloat = 0

    // The first Haven shows until the user chooses one, and after the chosen Haven is gone.
    private var chosen: UUID? {
        model.havens.first { $0.id == navigation.shownHavens.last }?.id ?? model.havens.first?.id
    }

    var body: some View {
        let isNarrow = width < Self.widthForTwoColumns
        let columns = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24)) : AnyLayout(HStackLayout(alignment: .top, spacing: 24))

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    PadTitle(title: "Havens", subtitle: "A Haven is a Mac that keeps your sessions running.")
                    Spacer()
                    Button(action: addHaven) {
                        Icon(.plus, size: 22)
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Palette.primaryButton, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a Haven")
                }
                columns {
                    list
                        .frame(maxWidth: isNarrow ? .infinity : 320)
                    if let chosen {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(model.havens.first { $0.id == chosen }?.name ?? "")
                                .font(.system(size: 22, weight: .bold))
                                .accessibilityAddTraits(.isHeader)
                            HavenDetails(id: chosen) {
                                navigation.shownHavens = []
                            }
                            // The questions and the problems belong to one Haven.
                            .id(chosen)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.leading, isNarrow ? 28 : 36)
            .padding(.trailing, isNarrow ? 20 : 28)
            .padding(.bottom, 32)
        }
        .refreshable {
            await model.retryNow()
        }
        .environment(\.cardFill, Palette.groupBackground)
        .onGeometryChange(for: CGFloat.self) { screen in
            screen.size.width
        } action: { newWidth in
            width = newWidth
        }
    }

    private var list: some View {
        VStack(spacing: 2) {
            ForEach(model.havens) { haven in
                let isChosen = haven.id == chosen

                Button {
                    navigation.shownHavens = [haven.id]
                } label: {
                    HavenRow(haven: haven, portal: model.portals[haven.id], problem: model.reachProblem(of: haven), hasAnArrow: false)
                        .background(isChosen ? Palette.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(6)
        .background(Palette.groupBackground, in: RoundedRectangle(cornerRadius: 14))
    }
}
