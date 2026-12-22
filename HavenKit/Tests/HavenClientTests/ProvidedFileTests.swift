import HavenClient
import Testing
import UniformTypeIdentifiers

struct ProvidedFileTests {
    @Test(arguments: [
        (["public.heic"], "public.heic"),
        (["public.heic", "public.jpeg"], "public.jpeg"),
        (["com.apple.live-photo-bundle", "public.heic"], "public.heic"),
        (["public.url", "public.png"], "public.png"),
        (["public.utf8-plain-text", "public.png"], "public.png"),
        (["com.adobe.pdf"], "com.adobe.pdf"),
        (["public.svg-image"], "public.svg-image"),
        (["public.zip-archive", "public.file-url"], "public.zip-archive"),
    ])
    func anImageOrAFileGoes(offered: [String], chosen: String) {
        #expect(ProvidedFile.type(among: offered)?.identifier == chosen)
    }

    @Test(arguments: [
        ["public.utf8-plain-text"],
        ["public.url", "public.utf8-plain-text"],
        ["com.apple.flat-rtfd", "public.utf8-plain-text"],
        ["public.url"],
        ["public.file-url"],
        ["public.folder"],
        [],
    ])
    func aTextALinkAndAFolderDoNotGo(offered: [String]) {
        #expect(ProvidedFile.type(among: offered) == nil)
    }

    @Test(arguments: [
        ("IMG_1234", UTType.heic, "IMG_1234.jpeg"),
        ("Offer", .pdf, "Offer.pdf"),
        ("Offer.pdf", .pdf, "Offer.pdf"),
        ("Notes of 3.12 with Tim", .pdf, "Notes of 3.12 with Tim.pdf"),
        ("logo", .svg, "logo.svg"),
        (nil, .zip, "file.zip"),
        ("", .zip, "file.zip"),
    ] as [(String?, UTType, String)])
    func aFileKeepsItsNameAndGetsAnExtension(suggested: String?, type: UTType, name: String) {
        #expect(ProvidedFile.name(suggested: suggested, type: type) == name)
    }
}
