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

import AppKit
import Observation

/// Finds out whether there is a newer version of this app, and installs it.
@MainActor @Observable final class Updates {
    private struct Release: Decodable {
        struct File: Decodable {
            let name: String
            let url: URL
            let digest: String?

            enum CodingKeys: String, CodingKey {
                case name, digest
                case url = "browser_download_url"
            }
        }

        let tag: String
        let files: [File]?

        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
            case files = "assets"
        }

        /// There is none for Intel.
        #if arch(arm64)
        private static let packageName = "anker-power-arm64.zip"
        #else
        private static let packageName = "anker-power-x86_64.zip"
        #endif

        var package: Installer.Package? {
            guard let file = files?.first(where: { $0.name == Self.packageName }),
                  let digest = file.digest
            else { return nil }
            return Installer.Package(url: file.url, digest: digest)
        }
    }

    enum Progress: Equatable {
        case none, installing, failed(String)
        /// It only runs after a restart.
        case installed
    }

    static let page = URL(string: "https://github.com/renaudallard/anker-power/releases/latest")!
    private static let latest =
        URL(string: "https://api.github.com/repos/renaudallard/anker-power/releases/latest")!

    private static let interval: Duration = .seconds(12 * 3600)
    /// The pause after a check that failed.
    private static let retry: Duration = .seconds(3600)

    /// The version to offer.
    private(set) var newer: String?
    private(set) var progress = Progress.none
    /// What to install it from. Without one there is only the page.
    private var package: Installer.Package?

    @ObservationIgnored private let current: String
    @ObservationIgnored private let installer: Installer
    @ObservationIgnored private let fetch: @Sendable () async throws -> Data

    init(current: String, app: URL = Bundle.main.bundleURL,
         fetch: @escaping @Sendable () async throws -> Data = Updates.fetch) {
        self.current = current
        installer = Installer(app: app)
        self.fetch = fetch
    }

    var canInstall: Bool { package != nil }

    /// Checks again and again until the calling task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let isDone = await check()
            try? await Task.sleep(for: isDone ? Self.interval : Self.retry)
        }
    }

    /// Returns false without a proper answer.
    func check() async -> Bool {
        guard let data = try? await fetch(),
              let release = try? JSONDecoder().decode(Release.self, from: data)
        else { return false }
        // The offer stays what it is while it is being installed.
        if progress == .installing || progress == .installed { return true }
        let version = String(release.tag.trimmingPrefix("v"))
        let isNewer = version.compare(current, options: .numeric) == .orderedDescending
        newer = isNewer ? version : nil
        package = isNewer && installer.isPossible ? release.package : nil
        progress = .none
        return true
    }

    func update() {
        Task {
            await install()
            if progress == .installed { restart() }
        }
    }

    func install() async {
        guard let newer, let package, progress != .installing, progress != .installed
        else { return }
        progress = .installing
        do {
            try await installer.install(newer, from: package)
            progress = .installed
        } catch {
            progress = .failed(error.localizedDescription)
        }
    }

    /// The new version has to wait until this one is gone, as two at once would
    /// fight for the charger and the power history.
    func restart() {
        guard let opener = try? Process.run(URL(filePath: "/bin/sh"), arguments: [
            "-c", "while kill -0 $0 2>/dev/null; do sleep 0.2; done; exec open \"$1\"",
            "\(ProcessInfo.processInfo.processIdentifier)", installer.app.path,
        ]) else { return }
        NSApplication.shared.terminate(nil)
        // Only a dialog keeps the app open. Quitting later is no restart.
        opener.terminate()
    }

    private nonisolated static func fetch() async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        // There is often no network yet when the Mac wakes up.
        configuration.waitsForConnectivity = true
        // It also waits when only GitHub is out of reach, by default for days.
        configuration.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(from: latest).0
    }
}
