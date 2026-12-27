import HavenClient
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Where the user gets an image or a file for a session: the menu of the drawing "Session · iPad ·
// Image menu", and the top row of the drawing "Session · iPhone · Menu".
enum ImageSource: String, Identifiable {
    case photoLibrary
    case camera
    case file

    var id: String { rawValue }
}

// The items of the menu. The button in the title bar of the iPad and the key "Add image" have the same
// menu.
struct AddImageItems: View {
    // The row at the top of the menu "…" has room for one word below each icon.
    var isARow = false
    let choose: (ImageSource) -> Void

    var body: some View {
        Button {
            choose(.photoLibrary)
        } label: {
            Label(isARow ? "Photos" : "Photo library", icon: .images, size: 19)
        }
        Button {
            choose(.camera)
        } label: {
            Label(isARow ? "Camera" : "Take photo", icon: .camera, size: 19)
        }
        .disabled(!CameraPicker.isAvailable)
        Button {
            choose(.file)
        } label: {
            Label(isARow ? "File" : "Choose file", icon: .file, size: 19)
        }
    }
}

// MARK: - The pickers of iOS

// The photo library of iOS. It is a program of its own, so Portal needs no access to the library.
struct PhotoPicker: UIViewControllerRepresentable {
    private static let mostPhotos = 10

    // An empty list after "Cancel".
    let onEnd: ([OutgoingFile]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onEnd: onEnd)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selection = .ordered
        configuration.selectionLimit = Self.mostPhotos
        // iOS then makes a JPEG of a HEIC photo, which a program such as Claude Code cannot read.
        configuration.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}

    final class Coordinator: PHPickerViewControllerDelegate {
        private let onEnd: ([OutgoingFile]) -> Void

        init(onEnd: @escaping ([OutgoingFile]) -> Void) {
            self.onEnd = onEnd
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onEnd(results.map(\.itemProvider).compactMap(OutgoingFile.init(from:)))
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    private nonisolated static let quality = 0.9

    // An empty list after "Cancel".
    let onEnd: ([OutgoingFile]) -> Void

    // False in the simulator.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onEnd: onEnd)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onEnd: ([OutgoingFile]) -> Void

        init(onEnd: @escaping ([OutgoingFile]) -> Void) {
            self.onEnd = onEnd
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let photo = info[.originalImage] as? UIImage else {
                onEnd([])
                return
            }
            onEnd([OutgoingFile(name: "photo.jpeg", isImage: true) { photo.jpegData(compressionQuality: quality) }])
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onEnd([])
        }
    }
}

struct FilePicker: UIViewControllerRepresentable {
    // An empty list after "Cancel".
    let onEnd: ([OutgoingFile]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onEnd: onEnd)
    }

    // iOS gives a copy in the temporary folder of Portal. So a file of iCloud is complete, and
    // Portal can read it after the picker closed. iOS removes the copy.
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onEnd: ([OutgoingFile]) -> Void

        init(onEnd: @escaping ([OutgoingFile]) -> Void) {
            self.onEnd = onEnd
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onEnd(urls.map(OutgoingFile.init(at:)))
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onEnd([])
        }
    }
}

// MARK: - An item that iOS gives

extension OutgoingFile {
    // An item of the photo library, of the clipboard or of a drop. Nil for a text, a link and a
    // folder. The load starts at once, because iOS gives the bytes of a drop only then.
    init?(from item: NSItemProvider) {
        guard let type = ProvidedFile.type(among: item.registeredTypeIdentifiers) else {
            return nil
        }
        let bytes = Self.load(type, of: item)
        self.init(name: ProvidedFile.name(suggested: item.suggestedName, type: type), isImage: ProvidedFile.isPicture(type)) {
            guard let data = await bytes() else {
                return nil
            }
            return ProvidedFile.isPicture(type) ? ImageFormat.readableBytes(of: data, type: type) : data
        }
    }

    // iOS removes the file when the call returns. The map of the file keeps its bytes, and a large
    // file is not in memory as a whole.
    private nonisolated static func load(_ type: UTType, of item: NSItemProvider) -> @Sendable () async -> Data? {
        let (loads, continuation) = AsyncStream.makeStream(of: Data?.self)
        item.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable file, _ in
            continuation.yield(file.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) })
            continuation.finish()
        }
        return {
            for await data in loads {
                return data
            }
            return nil
        }
    }
}
