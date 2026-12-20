import HavenLink
import SwiftUI

// The field for the text of a template. Each mark of a variable, such as {1}, has the colors of
// a token of the designs.
struct TemplateTextEditor: View {
    // The room that the editor of the system keeps around its text.
    #if os(iOS)
    private static let roomAroundTheText = EdgeInsets(top: 8, leading: 5, bottom: 8, trailing: 5)
    #else
    private static let roomAroundTheText = EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 5)
    #endif

    @Binding var text: String
    let fontSize: CGFloat
    // The room between two lines. The color box of a mark then does not touch the box of a
    // mark on the next line.
    let lineSpacing: CGFloat
    // The height of the field with one line of text. A tap anywhere in it reaches the editor.
    let minHeight: CGFloat
    // A text that needs more height than this scrolls inside the field.
    var maxHeight: CGFloat = .infinity

    @State private var styled = AttributedString()
    @State private var selection = AttributedTextSelection()
    // The text that has its colors. The editor adds attributes of its own to the styled text.
    // So a comparison of the styled text would start the work again and again.
    @State private var textWithColors: String?

    // A `TextEditor` does not always report the height of its text. So a hidden copy of the
    // text gives the field its height, and the editor lies over that copy.
    var body: some View {
        Text(textForTheHeight)
            .font(.system(size: fontSize, design: .monospaced))
            .lineSpacing(lineSpacing)
            .padding(Self.roomAroundTheText)
            .padding(.bottom, lineSpacing)
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: maxHeight, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                editor
            }
    }

    // A text draws no line for a line break at its end. The editor does.
    private var textForTheHeight: String {
        text.isEmpty || text.hasSuffix("\n") ? text + " " : text
    }

    private var editor: some View {
        TextEditor(text: textOfTheEditor, selection: $selection)
            .lineSpacing(lineSpacing)
            .scrollContentBackground(.hidden)
            .onAppear {
                show(text)
            }
            // The colors follow the characters. This place writes no text of the user: it also
            // runs for a text that `show` gave, and it can miss a key that comes while the
            // screen still works on the key before.
            .onChange(of: styled) {
                let characters = String(styled.characters)
                if characters != textWithColors {
                    textWithColors = characters
                    styled.transform(updating: &selection) { Self.color(&$0, size: fontSize) }
                }
            }
            // A different device, or the choice of a different template, gives a new text.
            .onChange(of: text) {
                if String(styled.characters) != text {
                    show(text)
                }
            }
    }

    // Only the editor of the system writes through this binding, and `show` does not. So a
    // write with new characters is a change of the user, and only such a write goes to the
    // template. A text that came from the template never goes back to it as typed text.
    private var textOfTheEditor: Binding<AttributedString> {
        Binding(get: { styled }, set: { written in
            let typed = TemplateText.typed(written: String(written.characters), inAnEditorWith: String(styled.characters))
            styled = written
            if let typed, typed != text {
                text = typed
            }
        })
    }

    private func show(_ text: String) {
        var shown = AttributedString(text)
        Self.color(&shown, size: fontSize)
        textWithColors = text
        styled = shown
    }

    // Sets the font and the colors of each part. The characters stay, so the place of the
    // cursor stays too.
    private static func color(_ text: inout AttributedString, size: CGFloat) {
        var start = text.startIndex
        for part in TemplateText.parts(of: String(text.characters)) {
            switch part {
            case .text(let plain):
                let end = text.index(start, offsetByCharacters: plain.count)
                text[start..<end].setAttributes(AttributeContainer()
                    .font(.system(size: size, design: .monospaced))
                    .foregroundColor(Palette.label))
                start = end
            case .mark(let number):
                let end = text.index(start, offsetByCharacters: TemplateText.mark(number).count)
                text[start..<end].setAttributes(AttributeContainer()
                    .font(.system(size: size, weight: .semibold, design: .monospaced))
                    .foregroundColor(Palette.accent)
                    .backgroundColor(Palette.selectedRow))
                start = end
            }
        }
    }
}

// The token of a variable, as in the designs: the mark in purple on a light purple box.
struct TemplateToken: View {
    let number: Int
    var fontSize: CGFloat = 12
    var height: CGFloat = 16
    var padding: CGFloat = 4
    var radius: CGFloat = 4

    var body: some View {
        Text(TemplateText.mark(number))
            .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, padding)
            .frame(height: height)
            .background(Palette.selectedRow, in: RoundedRectangle(cornerRadius: radius))
            .accessibilityLabel("Variable \(number)")
    }
}
