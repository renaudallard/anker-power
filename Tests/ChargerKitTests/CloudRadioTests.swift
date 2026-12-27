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
@testable import ChargerKit

/// The charger behind the cloud, from the login to its switches.
@MainActor @Suite final class CloudRadioTests {
    private let web = FakeWeb()
    private let wire = FakeWire()
    private let vault = FakeVault()
    private var account: CloudAccount
    private let defaults: UserDefaults
    private let suite = "CloudRadioTests-\(UUID())"
    private var radio: CloudRadio
    private var charger: Charger

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        account = CloudAccount(api: web.api, vault: vault)
        radio = CloudRadio(account: account, wire: wire, timing: Self.timing())
        charger = Charger(radio: radio, defaults: defaults, timing: Self.chargerTiming)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The Mac may be busy with other tests.
    private static func timing(opening: Duration = .seconds(60)) -> CloudRadio.Timing {
        .init(opening: opening, search: .milliseconds(5), ping: .milliseconds(20))
    }

    private static var chargerTiming: Charger.Timing {
        var timing = Charger.Timing()
        timing.refresh = .milliseconds(5)
        timing.retry = .milliseconds(1)
        return timing
    }

    private func wait(sourceLocation: SourceLocation = #_sourceLocation,
                      until isDone: () -> Bool) async throws {
        for _ in 0..<5000 where !isDone() {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(isDone(), "stuck as \(charger.state)", sourceLocation: sourceLocation)
    }

    private func signIn() async throws {
        try await account.signIn(email: "a@b.c", password: "p", country: "BE")
        charger.start()
    }

    private func becomeReady() async throws {
        try await signIn()
        try await wait { !charger.found.isEmpty }
        charger.choose(charger.found[0])
        try await wait { charger.status != nil }
        #expect(charger.state == .ready)
    }

    /// Like the next start of the program.
    private func restart(timing: CloudRadio.Timing = CloudRadioTests.timing()) {
        charger.use(FakeRadio())
        account = CloudAccount(api: web.api, vault: vault)
        radio = CloudRadio(account: account, wire: wire, timing: timing)
        charger = Charger(radio: radio, defaults: defaults, timing: Self.chargerTiming)
    }

    @Test func connectsAndSwitches() async throws {
        #expect(charger.state == .off(.signedOut))
        #expect(charger.isCloud)
        try await becomeReady()
        #expect(charger.found.map(\.name) == ["Desk"])
        #expect(charger.status?.controls[.c1]?.isOn == true)
        charger.perform(.switchPort(.c1, on: false))
        #expect(charger.isSwitching(.c1))
        try await wait { !charger.isSwitching(.c1) }
        #expect(charger.trouble == nil)
        let sent = try #require(wire.charger.requests.first { $0.message == 0x207 })
        #expect(sent.fields.raw(0xa1) == [0x22])
        #expect(sent.fields.byte(0xa2) == 0)
        #expect(sent.fields.byte(0xa3) == 0)
    }

    @Test func connectsAgainWithoutLogin() async throws {
        try await becomeReady()
        let requests = web.requests.count
        web.answers = [:]
        restart()
        try await wait { charger.status != nil }
        #expect(web.requests.count == requests)
        #expect(wire.passes.count == 2)
    }

    @Test func pingsWhileConnected() async throws {
        try await becomeReady()
        try await wait { wire.sent.count { $0 == MQTT.ping } >= 2 }
        charger.use(FakeRadio())
        #expect(wire.sent.last == MQTT.disconnect)
        let count = wire.sent.count
        try await Task.sleep(for: .milliseconds(60))
        #expect(wire.sent.count == count)
    }

    @Test func getsNewPassWhenOldOneFails() async throws {
        try await becomeReady()
        #expect(web.count(of: "get_user_mqtt_info") == 1)
        wire.failures = 1
        wire.post(.closed)
        try await wait { wire.passes.count == 3 && charger.state == .ready }
        #expect(web.count(of: "get_user_mqtt_info") == 2)
    }

    /// A login on the phone ends the one here, but not the pass.
    @Test func survivesLoginElsewhere() async throws {
        try await becomeReady()
        web.answers["get_user_mqtt_info"] = FakeWeb.signedOut
        wire.failures = 1
        wire.post(.closed)
        try await wait { wire.passes.count == 3 && charger.state == .ready }
        wire.post(.closed)
        try await wait { wire.passes.count == 4 && charger.state == .ready }
        #expect(vault.secret != nil)
    }

    @Test(arguments: [true, false]) func asksForLoginWhenNothingWorks(tells: Bool) async throws {
        try await becomeReady()
        web.answers["get_user_mqtt_info"] = FakeWeb.signedOut
        wire.accepts = false
        wire.hangsUp = !tells
        wire.post(.closed)
        try await wait { charger.state == .off(.signedOut) }
        #expect(vault.secret == nil)
        #expect(wire.passes.count == 3)
    }

    /// The network here may only let the web through.
    @Test func keepsPassWhileServerIsOutOfReach() async throws {
        try await becomeReady()
        web.answers["get_user_mqtt_info"] = FakeWeb.signedOut
        wire.failures = 4
        wire.post(.closed)
        try await wait { wire.passes.count == 6 && charger.state == .ready }
        #expect(vault.secret != nil)
    }

    @Test func keepsPassWhileServerIsBusy() async throws {
        try await becomeReady()
        web.answers["get_user_mqtt_info"] = FakeWeb.signedOut
        wire.accepts = false
        wire.refusal = MQTT.unavailable
        wire.post(.closed)
        try await wait { wire.passes.count >= 4 }
        wire.accepts = true
        try await wait { charger.state == .ready }
        #expect(vault.secret != nil)
    }

    @Test func keepsPassWhileServerIsSilent() async throws {
        try await becomeReady()
        web.answers["get_user_mqtt_info"] = FakeWeb.signedOut
        wire.isMute = true
        restart(timing: Self.timing(opening: .milliseconds(100)))
        try await wait { wire.passes.count >= 4 }
        #expect(vault.secret != nil)
        wire.isMute = false
        try await wait { charger.state == .ready }
    }

    @Test func dropsCancelledLogin() async {
        let login = Task { try await signIn() }
        login.cancel()
        await #expect(throws: CancellationError.self) { try await login.value }
        #expect(web.count(of: "login") == 1)
        #expect(vault.secret == nil)
        #expect(charger.state == .off(.signedOut))
    }

    @Test func keepsAccountBetweenRuns() async throws {
        #expect(account.user == nil)
        try await signIn()
        #expect(account.user == "user")
        #expect(vault.writes == 1)
        let later = CloudAccount(api: web.api, vault: vault)
        #expect(later.user == "user")
        #expect(vault.writes == 1)
        later.signOut()
        #expect(later.user == nil)
        #expect(vault.secret == nil)
    }

    @Test func waitsForNetwork() async throws {
        try await becomeReady()
        web.isReachable = false
        wire.failures = 4
        wire.post(.closed)
        try await wait { wire.passes.count == 6 && charger.state == .ready }
        #expect(vault.secret != nil)
    }

    @Test func givesUpOnSilentServer() async throws {
        try await becomeReady()
        wire.answers = false
        restart(timing: Self.timing(opening: .milliseconds(100)))
        let closings = wire.closings
        try await wait { wire.passes.count >= 4 }
        #expect(wire.closings >= closings + 2)
        wire.answers = true
        try await wait { charger.state == .ready }
    }

    @Test func keepsLookingForChargers() async throws {
        let list = web.answers["get_relate_and_bind_devices"]
        web.answers["get_relate_and_bind_devices"] = (200, #"{"code": 0, "data": {"data": []}}"#)
        try await signIn()
        try await wait { web.count(of: "get_relate_and_bind_devices") >= 2 }
        web.isReachable = false
        try await Task.sleep(for: .milliseconds(20))
        web.isReachable = true
        web.answers["get_relate_and_bind_devices"] = list
        try await wait { !charger.found.isEmpty }
        let count = web.requests.count
        try await Task.sleep(for: .milliseconds(30))
        #expect(web.requests.count == count)
    }

    @Test func asksForLoginWhenSearchIsRefused() async throws {
        web.answers["get_relate_and_bind_devices"] = FakeWeb.signedOut
        try await signIn()
        try await wait { charger.state == .off(.signedOut) }
        #expect(vault.secret == nil)
    }

    @Test func signsOut() async throws {
        try await becomeReady()
        radio.signOut()
        #expect(charger.state == .off(.signedOut))
        #expect(charger.status == nil)
        #expect(vault.secret == nil)
        restart()
        #expect(charger.state == .off(.signedOut))
    }

    @Test func ignoresOtherChargers() async throws {
        try await becomeReady()
        var packets: [[UInt8]] = []
        radio.listener = {
            if case .received(let packet) = $0 { packets.append(packet) }
        }
        try wire.push([1], topic: "dt/app/A2345/SERIAL12/param")
        try wire.push([2])
        try await wait { packets.contains([2]) }
        #expect(!packets.contains([1]))
    }

    /// The rules, names and history belong to the charger, not to the way.
    @Test func recognizesChargerFromBluetooth() async throws {
        let bluetooth = FakeRadio()
        bluetooth.charger.acceptedTokens = ["known"]
        defaults.set("known", forKey: "token")
        defaults.set(bluetooth.nearby.id.uuidString, forKey: "charger")
        web.answers["get_relate_and_bind_devices"] = (200, """
            {"code": 0, "data": {"data": [{"device_sn": "\(bluetooth.charger.serial)",
             "product_code": "A2345"}]}}
            """)
        charger.use(bluetooth)
        bluetooth.post(.on)
        try await wait { charger.status != nil }
        #expect(charger.id == bluetooth.nearby.id)

        var told: UUID?
        charger.listener = { id, _ in told = id }
        charger.use(radio)
        #expect(charger.status == nil)
        try await signIn()
        try await wait { !charger.found.isEmpty }
        #expect(charger.found[0].id != bluetooth.nearby.id)
        charger.choose(charger.found[0])
        #expect(charger.id == bluetooth.nearby.id)
        #expect(told == nil)
        charger.use(bluetooth)
        bluetooth.post(.on)
        try await wait { charger.status != nil }
        #expect(told == bluetooth.nearby.id)
    }

    /// What was kept in the cloud must still be there afterwards.
    @Test func keepsNumberOfChargerFromCloud() async throws {
        try await becomeReady()
        let id = try #require(charger.id)
        let bluetooth = FakeRadio()
        bluetooth.charger.serial = "SERIAL1"
        bluetooth.charger.acceptedTokens = ["known"]
        defaults.set("known", forKey: "token")
        charger.use(bluetooth)
        bluetooth.post(.on)
        try await wait { charger.state == .choosing && !charger.found.isEmpty }
        charger.choose(charger.found[0])
        try await wait { charger.status != nil }
        #expect(charger.id == bluetooth.nearby.id)
        restart()
        #expect(charger.id == id)
    }

    /// Nothing is kept yet for a charger that never answered.
    @Test func linksChargerAfterSilenceInCloud() async throws {
        wire.isChargerOnline = false
        try await signIn()
        try await wait { !charger.found.isEmpty }
        charger.choose(charger.found[0])
        try await wait { charger.state == .ready }
        let bluetooth = FakeRadio()
        bluetooth.charger.serial = "SERIAL1"
        bluetooth.charger.acceptedTokens = ["known"]
        defaults.set("known", forKey: "token")
        defaults.set(bluetooth.nearby.id.uuidString, forKey: "charger")
        charger.use(bluetooth)
        bluetooth.post(.on)
        try await wait { charger.status != nil }
        restart()
        #expect(charger.isCloud)
        #expect(charger.id == bluetooth.nearby.id)
    }

    /// Anker's servers carry every one of these.
    @Test func asksLessOften() async throws {
        charger.use(FakeRadio())
        var timing = Self.chargerTiming
        timing.poll = .milliseconds(1)
        charger = Charger(radio: radio, defaults: defaults, timing: timing)
        try await becomeReady()
        try await Task.sleep(for: .milliseconds(50))
        #expect(wire.charger.requests.count { $0.message == Command.readLive.message } == 1)
    }

    @Test func remembersChargerOfEachWay() async throws {
        let id = UUID().uuidString
        defaults.set(id, forKey: "charger")
        try await becomeReady()
        #expect(defaults.string(forKey: "charger") == id)
        #expect(defaults.string(forKey: "cloudCharger") == charger.found[0].id.uuidString)
        charger.forget()
        #expect(defaults.string(forKey: "charger") == id)
        #expect(defaults.string(forKey: "cloudCharger") == nil)
    }

    @Test func sendsNoPicture() async throws {
        try await becomeReady()
        let picture = ClockPicture.test(length: 3000)
        charger.picture = picture
        let id = picture.id.littleEndianBytes.hexDigits
        let count = wire.charger.requests.count
        try wire.push(wire.charger.seal(
            Frame.session, 0x311, hex("a10131 a20503\(id) a3020104 a4020105")))
        // The charger tells about a change after that.
        try wire.push(wire.charger.seal(Frame.session, 0x30a, hex("a10131 a2020105")))
        try await wait { wire.charger.requests.count > count }
        #expect(charger.pictureProgress == nil)
        #expect(!wire.charger.requests.contains { $0.message == 0x220 })
    }
}
