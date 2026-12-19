import Darwin
import Foundation
import Testing
@testable import HavenCore

struct ProgramBuildTests {
    private static let build = "21A1CA82-0410-3D9A-B227-2E48FB108268"
    private static let otherBuild = "7C3E9A10-55D2-3B6F-8E41-0A9D2F6B1C77"

    // The file of the program that runs this test.
    private static var thisProgram: URL {
        var size = UInt32(0)
        _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size))
        _NSGetExecutablePath(&path, &size)
        return URL(filePath: path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
    }

    private func file(with bytes: [UInt8]) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "program-build-\(UUID().uuidString)")
        try Data(bytes).write(to: file)
        return file
    }

    @Test func theBuildInTheFileOfAProgramIsTheBuildOfThatProgramWhenItRuns() throws {
        let running = try #require(ProgramBuild.ofThisProgram)

        let inTheFile = ProgramBuild.builds(inProgramAt: Self.thisProgram)

        #expect(UUID(uuidString: running) != nil)
        #expect(inTheFile.contains(running))
    }

    @Test func aFileThatIsNoProgramHasNoBuild() throws {
        let text = try file(with: Array("#!/bin/sh\necho no program\n".utf8))
        let short = try file(with: [0xCF, 0xFA])
        defer {
            try? FileManager.default.removeItem(at: text)
            try? FileManager.default.removeItem(at: short)
        }

        #expect(ProgramBuild.builds(inProgramAt: text).isEmpty)
        #expect(ProgramBuild.builds(inProgramAt: short).isEmpty)
        #expect(ProgramBuild.builds(inProgramAt: URL(filePath: "/tmp/no-such-program-\(UUID().uuidString)")).isEmpty)
    }

    @Test func aFileThatEndsInTheMiddleOfItsCommandsHasNoBuild() throws {
        let complete = try Data(contentsOf: Self.thisProgram)
        let start = Self.startOfTheFirstPart(in: complete)
        let cut = try file(with: Array(complete[start..<start + 40]))
        defer { try? FileManager.default.removeItem(at: cut) }

        #expect(ProgramBuild.builds(inProgramAt: cut).isEmpty)
    }

    // A file for more than one kind of processor starts with a list of its parts.
    private static func startOfTheFirstPart(in file: Data) -> Int {
        let magic = file.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard magic == 0xCAFE_BABE else {
            return 0
        }
        return Int(file[16..<20].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
    }

    @Test func theSameBuildNeedsNoNewStart() {
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: [Self.build], buildThatRuns: Self.build) == nil)
    }

    @Test func aDifferentBuildNeedsANewStart() {
        let reason = ProgramBuild.reasonForANewStart(buildsInTheApp: [Self.build], buildThatRuns: Self.otherBuild)

        #expect(reason == "It is build \(Self.otherBuild), and the app has build \(Self.build).")
    }

    @Test func aProgramOfBeforeTheBuildNeedsANewStart() {
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: [Self.build], buildThatRuns: nil) == "It does not tell its build.")
    }

    @Test func aBuildForOneOfTheProcessorsOfTheFileNeedsNoNewStart() {
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: [Self.otherBuild, Self.build], buildThatRuns: Self.build) == nil)
    }

    @Test func anAppThatFindsNoBuildInItsFileStartsNothingAgain() {
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: [], buildThatRuns: Self.build) == nil)
        #expect(ProgramBuild.reasonForANewStart(buildsInTheApp: [], buildThatRuns: nil) == nil)
    }
}
