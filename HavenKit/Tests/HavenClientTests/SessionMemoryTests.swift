import Testing
@testable import HavenLink

struct SessionMemoryTests {
    private static let megabyte: UInt64 = 1024 * 1024

    @Test(arguments: [
        (0, "0 MB"),
        (21 * megabyte, "21 MB"),
        (612 * megabyte + 300_000, "612 MB"),
        (999 * megabyte, "999 MB"),
        (1000 * megabyte, "1.0 GB"),
        (1024 * megabyte, "1.0 GB"),
        (1229 * megabyte, "1.2 GB"),
        (4403 * megabyte, "4.3 GB"),
        (21914 * megabyte, "21.4 GB"),
    ] as [(UInt64, String)])
    func theTextHasMegabytesBelow1000AndGigabytesFromThere(bytes: UInt64, text: String) {
        #expect(SessionMemory.text(forBytes: bytes) == text)
    }
}
