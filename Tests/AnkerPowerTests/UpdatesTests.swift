/*
 * Copyright (c) 2026 Renaud Allard <renaud@allard.it>
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

import ChargerKit
import CryptoKit
import Foundation
import Testing
@testable import AnkerPower

/// Small apps and archives of them in a folder of their own.
struct FakeRelease {
    enum Fault: CaseIterable {
        case missing, damaged, noArchive, noApp, otherApp, otherVersion, changed, newSystem
    }

    #if arch(arm64)
    static let name = "anker-power-arm64.zip"
    #else
    static let name = "anker-power-x86_64.zip"
    #endif

    let folder = FileManager.default.temporaryDirectory.appending(path: "FakeRelease-\(UUID())")
    var app: URL { folder.appending(path: "Applications/Renamed.app") }

    init() throws {
        try makeApp(at: app, version: "1.0")
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    var version: String? { info(of: app)?["CFBundleShortVersionString"] as? String }

    private func info(of app: URL) -> NSDictionary? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
    }

    private func makeApp(at url: URL, id: String = "test.fake", version: String,
                         system: String = "26.0") throws {
        let programs = url.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"),
                                         to: programs.appending(path: "Fake"))
        let info: NSDictionary = [
            "CFBundleIdentifier": id, "CFBundleExecutable": "Fake", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version, "LSMinimumSystemVersion": system,
        ]
        try info.write(to: url.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", url.path)
    }

    /// Version 2.0 of the app.
    func package(_ fault: Fault? = nil) throws -> Installer.Package {
        let name = "\(UUID())"
        let content = folder.appending(path: name)
        let new = content.appending(path: "Anker Power.app")
        let file = folder.appending(path: "\(name).zip")
        if fault == .noArchive {
            try Data(repeating: 7, count: 100_000).write(to: file)
        } else {
            try makeApp(at: fault == .noApp ? content.appending(path: "Other.app") : new,
                        id: fault == .otherApp ? "test.other" : "test.fake",
                        version: fault == .otherVersion ? "3.0" : "2.0",
                        system: fault == .newSystem ? "99.1" : "26.0")
            if fault == .changed {
                try Data("no".utf8).write(to: new.appending(path: "Contents/more"))
            }
            try run("/usr/bin/ditto", "-c", "-k", content.path, file.path)
        }
        let digest = "sha256:" + SHA256.hash(data: try Data(contentsOf: file)).hexDigits
        if fault == .missing { try FileManager.default.removeItem(at: file) }
        return Installer.Package(url: file, digest: fault == .damaged ? digest + "0" : digest)
    }

    @MainActor func updates(to package: Installer.Package,
                            name: String = Self.name) -> Updates {
        let answer = """
            {"tag_name": "v2.0", "assets": [
                {"name": "notes.txt", "browser_download_url": "file:///no", "digest": null},
                {"name": "\(name)", "browser_download_url": "\(package.url.absoluteString)",
                 "digest": "\(package.digest)"}]}
            """
        return Updates(current: "1.0", app: app) { Data(answer.utf8) }
    }

    private func run(_ program: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(program) \(arguments)")
    }
}

@Suite struct InstallerTests {
    private let release: FakeRelease

    init() throws { release = try FakeRelease() }

    /// The program of the old version goes on until it is told to end.
    @Test func replacesRunningApp() async throws {
        defer { release.remove() }
        let program = try Process.run(release.app.appending(path: "Contents/MacOS/Fake"),
                                      arguments: ["60"])
        defer { program.terminate() }
        let installer = Installer(app: release.app)
        #expect(installer.isPossible)
        try await installer.install("2.0", from: release.package())
        #expect(release.version == "2.0")
        #expect(program.isRunning)
        let beside = try FileManager.default.contentsOfDirectory(
            atPath: release.app.deletingLastPathComponent().path)
        #expect(beside == ["Renamed.app"])
        let new = try Process.run(release.app.appending(path: "Contents/MacOS/Fake"),
                                  arguments: ["0"])
        new.waitUntilExit()
        #expect(new.terminationStatus == 0)
    }

    @Test(arguments: FakeRelease.Fault.allCases)
    func keepsOldApp(_ fault: FakeRelease.Fault) async throws {
        defer { release.remove() }
        let package = try release.package(fault)
        let error = await #expect(throws: (any Error).self) {
            try await Installer(app: release.app).install("2.0", from: package)
        }
        let failure = error as? Installer.Failure
        switch fault {
        case .missing: #expect(error is URLError)
        case .damaged: #expect(failure == .damaged)
        case .noArchive: #expect(failure == .unreadable)
        case .noApp, .otherApp, .otherVersion, .changed: #expect(failure == .wrongApp)
        case .newSystem: #expect(failure == .needsSystem("99.1"))
        }
        #expect(release.version == "1.0")
    }

    @Test func needsPlaceItCanChange() throws {
        defer { release.remove() }
        let folder = release.app.deletingLastPathComponent()
        let files = FileManager.default
        for place in [folder, release.app] {
            try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: place.path)
            #expect(!Installer(app: release.app).isPossible)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path)
            #expect(Installer(app: release.app).isPossible)
        }
        #expect(!Installer(app: folder).isPossible)
    }
}

@MainActor @Suite struct UpdatesTests {
    private func offer(for current: String, _ answer: String) async -> (Bool, String?) {
        let updates = Updates(current: current) { Data(answer.utf8) }
        return (await updates.check(), updates.newer)
    }

    @Test func comparesVersions() async {
        for (current, latest, isNewer) in [
            ("0.1.0", "0.1.0", false), ("0.1.0", "0.1.1", true), ("0.9.0", "0.10.0", true),
            ("0.10.0", "0.9.0", false), ("1.0.0", "0.9.9", false), ("0.9.9", "1.0.0", true),
        ] {
            let answer = #"{"tag_name": "v\#(latest)", "draft": false}"#
            #expect(await offer(for: current, answer) == (true, isNewer ? latest : nil))
        }
    }

    @Test func offersNothingWithoutAnAnswer() async {
        let limited = #"{"message": "API rate limit exceeded", "status": "403"}"#
        #expect(await offer(for: "0.1.0", limited) == (false, nil))
        #expect(await offer(for: "0.1.0", "") == (false, nil))
        let offline = Updates(current: "0.1.0") { throw URLError(.notConnectedToInternet) }
        #expect(await !offline.check())
        #expect(offline.newer == nil)
    }

    /// An offer stays while GitHub is out of reach, and goes if the release does.
    @Test func followsReleases() async {
        let answers = Answers(["v0.2.0", nil, "v0.1.0"])
        let updates = Updates(current: "0.1.0") { try await answers.next() }
        #expect(await updates.check())
        #expect(updates.newer == "0.2.0")
        #expect(await !updates.check())
        #expect(updates.newer == "0.2.0")
        #expect(await updates.check())
        #expect(updates.newer == nil)
    }

    /// A second click and a check do not disturb it.
    @Test func installsOnce() async throws {
        let release = try FakeRelease()
        defer { release.remove() }
        let updates = release.updates(to: try release.package())
        #expect(await updates.check())
        try #require(updates.canInstall)
        async let first: Void = updates.install()
        while updates.progress == .none { await Task.yield() }
        #expect(updates.progress == .installing)
        await updates.install()
        #expect(await updates.check())
        #expect(updates.progress == .installing)
        await first
        #expect(updates.progress == .installed)
        await updates.install()
        #expect(await updates.check())
        #expect(updates.progress == .installed)
        #expect(updates.newer == "2.0")
        #expect(release.version == "2.0")
    }

    @Test func triesAgain() async throws {
        let release = try FakeRelease()
        defer { release.remove() }
        let package = try release.package()
        let hidden = package.url.appendingPathExtension("part")
        try FileManager.default.moveItem(at: package.url, to: hidden)
        let updates = release.updates(to: package)
        #expect(await updates.check())
        await updates.install()
        guard case .failed(let reason) = updates.progress else {
            Issue.record("\(updates.progress)")
            return
        }
        #expect(!reason.isEmpty)
        #expect(release.version == "1.0")
        try FileManager.default.moveItem(at: hidden, to: package.url)
        await updates.install()
        #expect(updates.progress == .installed)
        #expect(release.version == "2.0")
    }

    /// The page is all there is for an Intel Mac or a file without a checksum.
    @Test func offersOnlyThePage() async throws {
        let release = try FakeRelease()
        defer { release.remove() }
        let package = Installer.Package(url: release.app, digest: "sha256:0")
        let other = release.updates(to: package, name: "anker-power-other.zip")
        #expect(await other.check())
        #expect(other.newer == "2.0")
        #expect(!other.canInstall)
        await other.install()
        #expect(other.progress == .none)
        let answer = #"{"tag_name": "v2.0", "assets": [{"name": "\#(FakeRelease.name)", "#
            + #""browser_download_url": "file:///no"}]}"#
        let plain = Updates(current: "1.0", app: release.app) { Data(answer.utf8) }
        #expect(await plain.check())
        #expect(plain.newer == "2.0")
        #expect(!plain.canInstall)
    }

    private actor Answers {
        private var tags: [String?]

        init(_ tags: [String?]) { self.tags = tags }

        func next() throws -> Data {
            guard let tag = tags.removeFirst() else { throw URLError(.timedOut) }
            return Data(#"{"tag_name": "\#(tag)"}"#.utf8)
        }
    }
}
