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
import Testing
@testable import AnkerPower
@testable import ChargerKit

@MainActor @Suite struct CloudPartsTests {
    /// The keychain needs a user who is logged in at the Mac.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] != nil))
    func keepsSecret() {
        let vault = KeychainVault(service: "anker-power-test-\(UUID())")
        #expect(vault.read() == nil)
        for secret in ["one", "two"] {
            vault.write(Data(secret.utf8))
            #expect(vault.read() == Data(secret.utf8))
        }
        vault.write(nil)
        #expect(vault.read() == nil)
    }

    @Test func refusesBadCertificate() {
        let wire = NetworkWire()
        var events: [WireEvent] = []
        wire.listener = { events.append($0) }
        for certificate in ["", "nothing", "-----BEGIN CERTIFICATE-----\nAQID\n-----END-----"] {
            wire.open(with: CloudPass(user: "", app: "", thing: "", certificateID: "", host: "",
                                      certificate: certificate, privateKey: certificate))
        }
        #expect(events == [.closed, .closed, .closed])
    }

    @Test func acceptsGoodCertificate() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "CloudPartsTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let files = ["new.pem", "certificate.pem", "key.pem"].map { folder.appending(path: $0) }
        defer {
            for file in files + [folder] { try? FileManager.default.removeItem(at: file) }
        }
        for arguments in [
            ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=test",
             "-keyout", files[0].path, "-out", files[1].path],
            // Anker sends the key in this older form.
            ["rsa", "-in", files[0].path, "-out", files[2].path],
        ] {
            let openssl = Process()
            openssl.executableURL = URL(filePath: "/usr/bin/openssl")
            openssl.arguments = arguments
            openssl.standardError = FileHandle.nullDevice
            try openssl.run()
            openssl.waitUntilExit()
            try #require(openssl.terminationStatus == 0)
        }
        let key = try String(contentsOf: files[2], encoding: .utf8)
        #expect(key.hasPrefix("-----BEGIN RSA PRIVATE KEY-----"))
        #expect(NetworkWire.identity(CloudPass(
            user: "", app: "", thing: "", certificateID: "", host: "",
            certificate: try String(contentsOf: files[1], encoding: .utf8),
            privateKey: key)) != nil)
    }

    @Test func knowsCountries() {
        #expect(AnkerCountry.all.contains { $0.id == AnkerCountry.current })
        #expect(Set(AnkerCountry.all.map(\.name)).count == AnkerCountry.all.count)
        // These differ from the usual codes.
        #expect(!AnkerCountry.all.contains { ["UK", "EL"].contains($0.name) })
    }

    @Test func changesWay() throws {
        let suite = "CloudPartsTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let charger = Charger(radio: NoRadio(), defaults: defaults, timing: Charger.Timing())
        let api = CloudAPI(fetch: { _ in throw URLError(.notConnectedToInternet) })
        let vault = KeychainVault(service: suite)
        let route = Route(
            charger: charger, defaults: defaults,
            makeCloud: { CloudRadio(api: api, wire: NetworkWire(), vault: vault) },
            makeBluetooth: { NoRadio() })
        for usesCloud in [true, false, true] {
            route.change()
            #expect((route.cloud != nil) == usesCloud)
            #expect(charger.isCloud == usesCloud)
            #expect(defaults.bool(forKey: "usesCloud") == usesCloud)
            #expect(charger.state == .off(usesCloud ? .signedOut : .notReady))
        }
    }
}
