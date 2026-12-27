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

import Foundation
import Observation

/// Finds out whether there is a newer version of this app.
@MainActor @Observable final class Updates {
    private struct Release: Decodable {
        let tag: String

        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
        }
    }

    static let page = URL(string: "https://github.com/renaudallard/anker-power/releases/latest")!
    private static let latest =
        URL(string: "https://api.github.com/repos/renaudallard/anker-power/releases/latest")!

    private static let interval: Duration = .seconds(12 * 3600)
    /// The pause after a check that failed.
    private static let retry: Duration = .seconds(3600)

    /// The version to offer.
    private(set) var newer: String?

    @ObservationIgnored private let current: String
    @ObservationIgnored private let fetch: @Sendable () async throws -> Data

    init(current: String, fetch: @escaping @Sendable () async throws -> Data = Updates.fetch) {
        self.current = current
        self.fetch = fetch
    }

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
        let version = String(release.tag.trimmingPrefix("v"))
        let isNewer = version.compare(current, options: .numeric) == .orderedDescending
        newer = isNewer ? version : nil
        return true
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
