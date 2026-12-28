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
import Security

/// Puts a newer version in the place of an app, which may be running.
struct Installer {
    /// The file with a version, a zip archive.
    struct Package {
        let url: URL
        /// As GitHub writes it, "sha256:" and the digits.
        let digest: String
    }

    enum Failure: LocalizedError, Equatable {
        case notSent, damaged, unreadable, wrongApp, needsSystem(String)

        var errorDescription: String? {
            switch self {
            case .notSent: "GitHub did not send it."
            case .damaged: "The download is damaged."
            case .unreadable: "The app cannot read the download."
            case .wrongApp: "The download is not this version of the app."
            case .needsSystem(let version): "It needs macOS \(version) or later."
            }
        }
    }

    let app: URL

    /// Nothing can be changed on a disk image, or where macOS runs an app that
    /// was not moved to Applications. The app may also belong to somebody else.
    var isPossible: Bool {
        app.pathExtension == "app" && [app, app.deletingLastPathComponent()].allSatisfy {
            FileManager.default.isWritableFile(atPath: $0.path)
        }
    }

    /// Changes nothing if it fails.
    func install(_ version: String, from package: Package) async throws {
        let data = try await download(package.url)
        guard "sha256:" + SHA256.hash(data: data).hexDigits == package.digest
        else { throw Failure.damaged }

        // On the same volume as the app, so that both only have to trade places.
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appending(path: "app.zip")
        try data.write(to: archive)
        try await unpack(archive, into: folder)
        let new = folder.appending(path: "Anker Power.app")
        try check(new, version)
        guard renamex_np(new.path, app.path, UInt32(RENAME_SWAP)) == 0
        else { throw POSIXError(POSIXError.Code(rawValue: errno) ?? .EIO) }
    }

    private func download(_ url: URL) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        if let response = response as? HTTPURLResponse, response.statusCode != 200 {
            throw Failure.notSent
        }
        return data
    }

    private func unpack(_ archive: URL, into folder: URL) async throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, folder.path]
        process.standardError = FileHandle.nullDevice
        let status = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
        guard status == 0 else { throw Failure.unreadable }
    }

    /// The signature tells that the app is complete, but not who made it.
    private func check(_ new: URL, _ version: String) throws {
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode
            | kSecCSCheckAllArchitectures)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard let id = Bundle(url: app)?.bundleIdentifier,
              SecRequirementCreateWithString(
                "identifier \"\(id)\"" as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              let info = Bundle(url: new)?.infoDictionary,
              info["CFBundleShortVersionString"] as? String == version
        else { throw Failure.wrongApp }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if let needed = info["LSMinimumSystemVersion"] as? String,
           needed.compare("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
                          options: .numeric) == .orderedDescending {
            throw Failure.needsSystem(needed)
        }
    }
}
