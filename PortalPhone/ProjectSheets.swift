import HavenClient
import HavenLink
import HavenWire
import SwiftUI

struct AddProjectRequest: Identifiable {
    let haven: UUID

    var id: UUID { haven }
}

// A project of one Haven, for its sheet or its question.
struct ProjectRoute: Identifiable {
    let haven: UUID
    let project: Project

    var id: UUID { project.id }
}

// The sheet "Add project" asks for a folder on the Mac with Haven and for a name. Haven gives
// the folders, because they are on the Mac. A tap on a folder chooses it. The arrow at its right
// opens it.
struct AddProjectSheet: View {
    private static let rowHeight: CGFloat = 48
    private static let rowsInView = 5

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var haven: UUID
    @State private var listing: LinkFolders?
    // The name of the chosen folder inside the open folder. Nil for the open folder itself.
    @State private var chosen: String?
    @State private var name = ""
    @State private var nameIsFromTheFolder = true
    @State private var isAdding = false
    @State private var failure: String?
    @FocusState private var nameHasFocus: Bool

    init(request: AddProjectRequest) {
        _haven = State(initialValue: request.haven)
    }

    private var portal: PortalModel? {
        model.portals[haven]
    }

    private var havenName: String {
        model.havens.first { $0.id == haven }?.name ?? "the Mac"
    }

    private var folder: String? {
        guard let listing else {
            return nil
        }
        return chosen.map(listing.path(of:)) ?? listing.path
    }

    private var proposedName: String {
        guard let listing, let folder else {
            return ""
        }
        return listing.proposedProjectName(for: folder)
    }

    private var canAdd: Bool {
        folder != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty && portal?.isConnected == true && !isAdding
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if model.ownHavens.count > 1 {
                        HavenField(haven: $haven)
                    }
                    VStack(spacing: 8) {
                        StepHeader(number: 1, title: "Folder on \(havenName)")
                        folderBrowser
                    }
                    VStack(spacing: 8) {
                        StepHeader(number: 2, title: "Name")
                        TextField("Name", text: $name)
                            .font(.system(size: 17))
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                            .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(nameHasFocus ? Palette.accent : .clear, lineWidth: 2))
                            .onChange(of: name) { _, newName in
                                nameIsFromTheFolder = newName.isEmpty || newName == proposedName
                            }
                        GroupHint(text: "Portal shows this name on every device.")
                            .padding(.horizontal, 4)
                        if let failure, listing != nil {
                            GroupHint(text: failure, color: Palette.redText)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Palette.listBackground)
            .navigationTitle("Add project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(!canAdd)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canAdd ? Palette.label : Palette.tertiaryLabel)
                }
            }
            // The folders of a different Haven take the place of the list.
            .task(id: haven) {
                listing = nil
                chosen = nil
                failure = nil
                await open(nil)
                #if DEBUG
                await showTheFolderOfTheLaunchArguments()
                #endif
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 560, height: model.ownHavens.count > 1 ? 640 : 600))
    }

    #if DEBUG
    private func showTheFolderOfTheLaunchArguments() async {
        if let folder = DebugLaunch.folder {
            await open(folder)
        }
        if let child = DebugLaunch.folderToChoose, listing?.folders.contains(child) == true {
            choose(child)
        }
    }
    #endif

    private var folderBrowser: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if let listing {
                        show(listing.parentPath)
                    }
                } label: {
                    Icon(.chevronLeft, size: 18)
                        .frame(width: 30, height: 30)
                        .background(Palette.neutralFill, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(listing == nil || listing?.path == "/")
                .accessibilityLabel("Up one folder")

                if let listing {
                    Crumbs(listing: listing, open: show)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            RowSeparator(inset: 0)

            // The list keeps the height of five folders. So the step "Name" stays in view.
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let listing {
                        ForEach(listing.folders, id: \.self) { child in
                            if child != listing.folders.first {
                                RowSeparator(inset: 46)
                            }
                            row(of: child, in: listing)
                        }
                    } else if let failure {
                        Text(failure)
                            .font(.system(size: 15))
                            .foregroundStyle(Palette.redText)
                            .multilineTextAlignment(.center)
                            .padding(20)
                    } else {
                        Spinner(size: 18)
                            .padding(20)
                    }
                }
            }
            // A different folder is a new list. So its first folder is in view.
            .id(listing?.path)
            .frame(height: CGFloat(Self.rowsInView) * Self.rowHeight + CGFloat(Self.rowsInView - 1))
        }
        .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func row(of child: String, in listing: LinkFolders) -> some View {
        let isChosen = chosen == child
        let projectName = portal?.snapshot.projects.first { $0.folder == listing.path(of: child) }?.name

        return HStack(spacing: 0) {
            Button {
                choose(child)
            } label: {
                HStack(spacing: 12) {
                    Icon(.folder, size: 20)
                        .foregroundStyle(Palette.accent)
                    Text(child)
                        .font(.system(size: 16, weight: isChosen ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let projectName {
                        Text(projectName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 6))
                    }
                    if isChosen {
                        Icon(.check, size: 19)
                            .foregroundStyle(Palette.accent)
                    }
                }
                .padding(.leading, 14)
                .frame(height: Self.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen ? .isSelected : [])

            Button {
                show(listing.path(of: child))
            } label: {
                Icon(.chevronRight, size: 16)
                    .foregroundStyle(Palette.tertiaryLabel)
                    .padding(.leading, 12)
                    .padding(.trailing, 14)
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(child)")
        }
    }

    private func choose(_ child: String) {
        chosen = chosen == child ? nil : child
        if nameIsFromTheFolder {
            name = proposedName
        }
    }

    private func show(_ path: String) {
        Task {
            await open(path)
        }
    }

    // Nil opens the home folder of the Mac.
    private func open(_ path: String?) async {
        guard let portal else {
            return
        }
        let asked = haven
        do {
            let opened = try await portal.connection.folders(in: path)
            // The user can choose a different Haven before the answer arrives.
            guard asked == haven else {
                return
            }
            listing = opened
            chosen = nil
            failure = nil
            if nameIsFromTheFolder {
                name = proposedName
            }
        } catch {
            guard asked == haven else {
                return
            }
            failure = error.localizedDescription
        }
    }

    private func add() {
        guard let portal, let folder, canAdd else {
            return
        }
        let name = name
        isAdding = true
        failure = nil
        Task {
            do {
                _ = try await portal.connection.addProject(name: name, folder: folder)
                isAdding = false
                dismiss()
            } catch {
                isAdding = false
                failure = error.localizedDescription
            }
        }
    }
}

// The path above the list of folders. A tap on a step opens that folder. A long path scrolls.
// Its end stays in view.
private struct Crumbs: View {
    let listing: LinkFolders
    let open: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            steps
            ScrollView(.horizontal) {
                steps
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)
        }
    }

    private var steps: some View {
        let crumbs = listing.crumbs

        return HStack(spacing: 5) {
            ForEach(crumbs) { crumb in
                if crumb.id != crumbs.first?.id {
                    Text("›")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                let isLast = crumb.id == crumbs.last?.id
                Button(crumb.name) {
                    open(crumb.path)
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: isLast ? .semibold : .regular))
                .foregroundStyle(isLast ? Palette.label : Palette.secondaryLabel)
                .lineLimit(1)
                .fixedSize()
            }
        }
    }
}

struct RenameProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let portal: PortalModel
    let project: Project
    @State private var name: String
    @FocusState private var nameHasFocus: Bool

    init(portal: PortalModel, project: Project) {
        self.portal = portal
        self.project = project
        _name = State(initialValue: project.name)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func save() {
        guard canSave else {
            return
        }
        portal.rename(project, to: name)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ListCard(radius: 14) {
                        TextField("Name", text: $name)
                            .font(.system(size: 17))
                            .focused($nameHasFocus)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                    }
                    HStack(spacing: 10) {
                        Icon(.folder, size: 18)
                            .foregroundStyle(Palette.secondaryLabel)
                        Text("Folder")
                            .font(.system(size: 17))
                        Text(portal.shortPath(of: project.folder))
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.secondaryLabel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(Palette.listCard, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                    GroupHint(text: "Portal shows this name on every device. The folder itself keeps its name.")
                }
                .padding(16)
            }
            .background(Palette.listBackground)
            .navigationTitle("Rename project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!canSave)
                        // The text colors of the design take the faded look from a button that is off.
                        .foregroundStyle(canSave ? Palette.label : Palette.tertiaryLabel)
                }
            }
            .onAppear {
                nameHasFocus = true
            }
        }
        .tint(Palette.accent)
        .designTextColors()
        .sheetSize(onTheIPad: CGSize(width: 540, height: 290), heightOnTheIPhone: 380)
    }
}
