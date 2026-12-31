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
import Foundation
import Observation
import SwiftUI
import Testing
@testable import AnkerPower
@testable import ChargerKit

@MainActor @Observable private final class Reading {
    var status: ChargerStatus

    init(status: ChargerStatus) { self.status = status }
}

/// Draws the screens, and keeps the pictures if SCREENS names a folder.
@MainActor @Suite struct ScreenTests {
    private static let icon = URL(filePath: #filePath)
        .appending(path: "../../../icons/AppIcon.iconset/icon_512x512.png").standardized

    private struct NoThermometer: Thermometer {
        func temperature() async -> Double? { nil }
    }

    private static let answer: [(tag: UInt8, value: [UInt8])] = [
        (0xa2, [0x44, 0x08]), (0xa3, [0, 0]),
        (0xa4, [1, 0x20, 0x4e, 0xe0, 0x0e, 0x00, 0x1e]),
        (0xa5, [1, 0x28, 0x23, 0xd0, 0x07, 0x08, 0x07]),
        (0xa6, [0, 0, 0, 0, 0, 0, 0]), (0xa7, [0, 0, 0, 0, 0, 0, 0]),
        (0xa8, [1, 0x88, 0x13, 0xf4, 0x01, 0xfa, 0x00]), (0xa9, [0, 0, 0, 0, 0, 0, 0]),
        (0xaa, [1, 0xff, 12, 0, 0, 0xff, 12, 0, 0, 0] + [0, 0, 0, 0, 0, 0, 0, 0, 2]),
        (0xab, [1, 1, 7, 30, 0x1f, 1, 22, 0, 0x7f, 1] + [0x10, 0x0e, 0, 0, 0x20, 0x03, 0, 0, 1]),
        (0xac, [0, 0xff, 12, 0, 0, 0xff, 12, 0, 0, 0] + [0, 0, 0, 0, 0, 0, 0, 0, 1]),
        (0xad, [1, 0xff, 12, 0, 0, 0xff, 12, 0, 0, 0] + [0, 0, 0, 0, 0, 0, 0, 0, 1]),
        (0xae, [1, 0xff, 12, 0, 0, 0xff, 12, 0, 0, 0] + [0, 0, 0, 0, 0, 0, 0, 0, 1]),
        (0xb0, [2]), (0xb1, [5]), (0xb2, [0, 0]), (0xb3, [60]), (0xb4, [0]), (0xb5, [1]),
        (0xb7, [0xff, 0x06]), (0xb8, [1, 0, 70, 65, 45, 45, 24]), (0xb9, [9, 0, 21, 30, 0x1f]),
        (0xba, [0x3b, 0, 0, 0x3b, 0, 0, 0x3b, 0, 0, 0x3b, 0, 0]), (0xbb, [1]),
        (0xbd, [0xac, 0x05, 0, 0, 0xe8, 0x04, 0, 0]
            + [0xfa, 0xff, 0xfb, 0xff, 0xfa, 0xff, 0xfb, 0xff]),
        (0xbe, [0x01, 0x00, 0x4d, 0x00] + Array(repeating: 0xff, count: 12)),
        (0xbf, [1]),
    ]

    private func status(mode: ChargingMode = .automatic) throws -> ChargerStatus {
        var writer = FieldWriter()
        for (tag, value) in Self.answer {
            writer.typed(tag, value)
        }
        let fields = try #require(Fields([0] + writer.bytes))
        var status = try #require(ChargerStatus(fields, from: .a2345))
        status.apply(.setMode(mode))
        return status
    }

    private func ports() throws -> PortsView {
        let status = try status()
        return PortsView(settings: status.settings) { status }
    }

    /// The same buttons as the real window, as they take room from the tabs.
    private static let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]

    /// Something to do once a page is drawn, and what that has to change on it
    /// or leave alone, measured from the top left.
    private struct Change {
        let changed: [CGRect]
        var same: [CGRect] = []
        let perform: @MainActor () async throws -> Void
    }

    private func draw(_ name: String, height: CGFloat = 620, thermostat: Thermostat? = nil,
                      updates: Updates? = nil, portNames: [PortGroup: String] = [:],
                      isCloud: Bool = false, model: ChargerModel = .a2345,
                      _ view: some View, then change: Change? = nil) async throws {
        let suite = "ScreenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        defaults.set(UUID().uuidString, forKey: "charger")
        defaults.set(model.rawValue, forKey: "model")
        let charger = Charger(radio: NoRadio(isCloud: isCloud), defaults: defaults,
                              timing: Charger.Timing())
        let names = Names(charger: charger, defaults: defaults)
        for (group, name) in portNames { names[group] = name }
        charger.picture = ClockPicture(imageAt: Self.icon)
        let vault = NoVault()
        let host = NSHostingView(rootView: view
            .environment(charger)
            .environment(Route(charger: charger, defaults: defaults, makeAccount: {
                CloudAccount(api: CloudAPI(), vault: vault)
            }))
            .environment(updates ?? Updates(current: "1"))
            .environment(names)
            .environment(thermostat ?? Thermostat(charger: charger, devices: { [] }) {
                NoThermometer()
            }))
        _ = NSApplication.shared
        host.frame = NSRect(x: 0, y: 0, width: AnkerPowerApp.windowWidth, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: Self.style, backing: .buffered,
                              defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // The tabs are in the toolbar, which belongs to the window.
        host.sceneBridgingOptions = .all
        host.layoutSubtreeIfNeeded()
        let frame = try #require(host.superview)
        try await Task.sleep(for: .milliseconds(300))
        if let change {
            let areas = (change.changed + change.same).map { frame.convert($0, from: host) }
            let before = try areas.map { try colors(of: picture(of: frame, in: $0)) }
            try await change.perform()
            try await Task.sleep(for: .milliseconds(300))
            for (index, area) in areas.enumerated() {
                // Drawn in another way, a color may be rounded to the one beside it.
                let after = try colors(of: picture(of: frame, in: area))
                let isChanged = zip(before[index], after).contains { abs(Int($0) - Int($1)) > 4 }
                #expect(isChanged == (index < change.changed.count), "\(name), area \(index)")
            }
        }
        let page = try picture(of: frame, in: frame.bounds)
        window.close()
        // macOS may ask the user about the keychain.
        if !isCloud, !model.knowsAccounts { #expect(vault.reads == 0) }
        let png = try #require(page.representation(using: .png, properties: [:]))
        if let folder = ProcessInfo.processInfo.environment["SCREENS"] {
            try png.write(to: URL(filePath: folder).appending(path: "\(name).png"))
        }
    }

    private func picture(of view: NSView, in area: NSRect) throws -> NSBitmapImageRep {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: area))
        view.cacheDisplay(in: area, to: picture)
        return picture
    }

    private func colors(of picture: NSBitmapImageRep) throws -> [UInt8] {
        let bytes = try #require(picture.bitmapData)
        try #require(picture.bitsPerSample == 8 && !picture.isPlanar)
        return (0..<picture.pixelsHigh).flatMap { row in
            UnsafeBufferPointer(start: bytes + row * picture.bytesPerRow,
                                count: picture.pixelsWide * picture.bitsPerPixel / 8)
        }
    }

    /// As large as the smallest window.
    private func drawConnection(_ name: String, _ state: Charger.State, isCloud: Bool = false,
                                isUnstable: Bool = false, _ charger: FoundCharger) async throws {
        try await draw(name, height: 480, isCloud: isCloud, model: charger.model, ConnectionView(
            state: state, found: [charger], isUnstable: isUnstable)
            .windowFrame(minWidth: AnkerPowerApp.windowWidth))
    }

    @Test func drawsWindow() async throws {
        try await draw("window-start", ContentView())
        try await draw("window", StatusView(status: try status()))
        let updates = Updates(current: "0.9") { Data(#"{"tag_name": "v0.10"}"#.utf8) }
        #expect(await updates.check())
        try await draw("window-update", updates: updates, ContentView())
    }

    @Test func drawsUpdate() async throws {
        let release = try FakeRelease()
        defer { release.remove() }
        let updates = try release.updates(to: release.package())
        #expect(await updates.check())
        try await draw("update-offer", updates: updates, ContentView())
        await updates.install()
        #expect(updates.progress == .installed)
        try await draw("update-done", updates: updates, ContentView())
        let broken = try release.updates(to: release.package(.damaged))
        #expect(await broken.check())
        await broken.install()
        try await draw("update-failed", updates: broken, ContentView())
    }

    @Test func drawsPorts() async throws {
        try await draw("ports", try ports())
        try await draw("ports-names", portNames: [.c1: "Laptop", .a: "Watch and headphones"],
                       try ports())
    }

    @Test func followsReadings() async throws {
        let reading = try Reading(status: status())
        var writer = FieldWriter()
        writer.typed(0xa5, [1, 0x28, 0x23, 0xd0, 0x07, 0x08, 0x07])
        let fields = try #require(Fields(writer.bytes))
        // The icons, what is connected, the watts and the total, all beside the
        // end of the green bar.
        let columns = [(30, 30), (72, 120), (480, 55), (560, 50)].map { x, width in
            CGRect(x: x, y: 0, width: width, height: 620)
        }
        let page = PortsView(settings: reading.status.settings) { reading.status }
        try await draw("ports-live", page, then: Change(changed: columns) {
            reading.status.update(live: fields)
        })
    }

    @Test func drawsTimes() async throws {
        let control = try #require(try status().controls[.c2])
        try await draw("times", TimesView(group: .c2, control: control, hasSchedules: true))
    }

    @Test(arguments: ChargingMode.allCases)
    func drawsCharging(_ mode: ChargingMode) async throws {
        try await draw("charging-\(mode)", ChargingView(status: try status(mode: mode)))
    }

    @Test func drawsSavedLimits() async throws {
        let suite = "ScreenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let limits = try #require(try status().limits)
        var draft = LimitsDraft(limits)
        for (group, watts) in [(PortGroup.c1, 100), (.c3, 0), (.c4, 0)] {
            draft[watts: group] = watts
        }
        var saved = SavedLimits(Data())
        saved["Desk"] = limits
        saved["Travel"] = draft.limits
        defaults.set(saved.data, forKey: ChargingView.savedKey)
        for mode in [ChargingMode.automatic, .custom] {
            let view = ChargingView(status: try status(mode: mode)).defaultAppStorage(defaults)
            try await draw("saved-\(mode)", height: 860, view)
        }
    }

    @Test func tellsChangesOfLimits() throws {
        let limits = try #require(try status().limits)
        var draft = LimitsDraft(limits)
        #expect(limits.changes(from: limits) == ["New limits: \(limits.summary)."])
        draft[.scp, .c1] = false
        draft[watts: .c4] = 20
        draft[watts: .c3] = 0
        #expect(draft.limits.changes(from: limits) == [
            "New limits: \(draft.limits.summary).",
            "Other fast charging protocols on USB-C 1, USB-C 4.",
        ])
        draft = LimitsDraft(limits)
        draft.endsByItself = true
        #expect(draft.limits.changes(from: limits).count == 2)
        #expect(limits.changes(from: draft.limits).count == 2)
        #expect(limits.changes(from: draft.limits) != draft.limits.changes(from: limits))
    }

    @Test func drawsProtocols() async throws {
        let limits = try #require(try status().limits)
        let draft = LimitsDraft(limits)
        try await draw("protocols", ProtocolsView(group: .c1, draft: .constant(draft)))
        #expect(ChargingProtocols.all.allSatisfy { !$0.name.isEmpty && !$0.advice.isEmpty })
    }

    @Test func namesDevices() async throws {
        let status = try status()
        #expect(status.device(on: .c1) == "MacBook Pro 14\" M5 (2025)")
        #expect(status.device(on: .c2) == "Samsung")
        #expect(status.device(on: .c3) == nil)
        for (brand, number, name) in [
            (0x1, 0x1, "iPhone 12 series"), (0x1, 0x25, "iPad Air 4 (2020)"),
            (0x1, 0x54, "HomePod Mini"), (0x1, 0x62, "iPhone Duo"), (0x1, 0x0, nil),
            (0x1, 0x63, nil), (0x1, 0xffff, nil), (0xa, 0x4, "Anker Power Bank 5K"),
            (0xa, 0x3, nil), (0xe, 0x5, "YOGA Air 15s (2025)"), (0xe, 0x6, nil), (0x2, 0x1, nil),
        ] as [(UInt16, UInt16, String?)] {
            #expect(DeviceModel(brand: brand, number: number).name == name)
        }
        for brand in DeviceModel.known {
            #expect(Set(brand.names).count == brand.names.count)
        }
        try await draw("devices", KnownDevicesView())
    }

    @Test func drawsTemperature() async throws {
        let suite = "ScreenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        defaults.set(UUID().uuidString, forKey: "charger")
        let charger = Charger(radio: NoRadio(), defaults: defaults, timing: Charger.Timing())
        let screen = USBDevice(vendor: 1, product: 2, serial: "A", name: "Screen")
        let other = USBDevice(vendor: 1, product: 2, serial: "B", name: "Screen")
        for (name, devices) in [("", [screen]), ("-unreadable", nil)] as [(String, [USBDevice]?)] {
            let thermostat = Thermostat(
                charger: charger, defaults: defaults, timing: Thermostat.Timing(),
                devices: { devices }) { CPUThermometer() }
            thermostat.set(TemperatureRule(isOn: true, turnOnAt: nil, turnOffAt: 80,
                                           device: screen), for: .c1)
            thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60,
                                           device: screen), for: .c4)
            thermostat.set(TemperatureRule(isOn: true), for: .c3)
            thermostat.set(TemperatureRule(isOn: true, turnOnAt: 55, turnOffAt: 85,
                                           device: other), for: .a)
            #expect(thermostat.rule(for: .a).turnOffAt == 85)
            // Looking for the sensors takes a moment.
            for _ in 0..<500 where thermostat.temperature == nil && !thermostat.isUnreadable {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(thermostat.devices == devices)
            #expect(thermostat.areDevicesUnreadable == (devices == nil))
            try await draw("temperature" + name, height: 1000, thermostat: thermostat,
                           TemperatureView())
            try await draw("ports-temperature" + name, thermostat: thermostat, try ports())
        }
    }

    @Test(arguments: [
        (75, 60, "On from 75 °C, off again at 60 °C"),
        (60, 75, "Off from 75 °C, on again at 60 °C"),
        (75, nil, "On at 75 °C or more"),
        (nil, 75, "Off at 75 °C or more"),
        (70, 70, "Choose two different temperatures."),
        (nil, nil, "Choose at least one temperature."),
    ] as [(Int?, Int?, String)])
    func describesRule(on: Int?, off: Int?, text: String) {
        #expect(TemperatureRule(isOn: true, turnOnAt: on, turnOffAt: off).summary == text)
    }

    /// Only a fan turns off without the device.
    @Test(arguments: [
        (75, 60, "On from 75 °C with Hub, off again at 60 °C or without it"),
        (60, 75, "Off from 75 °C, on again at 60 °C with Hub"),
        (75, nil, "On at 75 °C or more with Hub, off without it"),
        (nil, 75, "Off at 75 °C or more"),
        (70, 70, "Choose two different temperatures."),
    ] as [(Int?, Int?, String)])
    func describesRuleWithDevice(on: Int?, off: Int?, text: String) {
        let hub = USBDevice(vendor: 1, product: 2, serial: nil, name: "Hub")
        #expect(TemperatureRule(isOn: true, turnOnAt: on, turnOffAt: off, device: hub).summary
            == text)
    }

    /// While the rule does nothing, its temperatures would mislead.
    @Test(arguments: [true, false]) func tellsWhatRuleWaitsFor(isConnected: Bool) async throws {
        let suite = "ScreenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        defaults.set(UUID().uuidString, forKey: "charger")
        let charger = Charger(radio: NoRadio(), defaults: defaults, timing: Charger.Timing())
        let screen = USBDevice(vendor: 1, product: 2, serial: "A", name: "Screen")
        let thermostat = Thermostat(
            charger: charger, defaults: defaults, timing: Thermostat.Timing(),
            devices: { isConnected ? [screen] : [] }) { NoThermometer() }
        let fan = TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60, device: screen)
        let other = TemperatureRule(isOn: true, turnOnAt: 60, turnOffAt: 75, device: screen)
        thermostat.set(fan, for: .c1)
        thermostat.set(other, for: .c2)
        for _ in 0..<500 where thermostat.devices == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(thermostat.summary(for: .c1) == (isConnected ? fan.summary : "Waits for Screen"))
        #expect(thermostat.summary(for: .c2) == other.summary)
    }

    @Test func tellsUnreadableDevices() {
        var rule = TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60)
        #expect(rule.unreadableDevices == "The USB devices of this Mac cannot be read.")
        rule.device = USBDevice(vendor: 1, product: 2, serial: nil, name: "Hub")
        #expect(rule.unreadableDevices
            == "The USB devices of this Mac cannot be read, so the port does not turn on.")
    }

    @Test func namesSameDevicesApart() {
        let devices = [(2, "A", "Screen"), (2, "B", "Screen"), (0x9a39, nil, "Hub")].map {
            USBDevice(vendor: 1, product: $0, serial: $1, name: $2)
        }
        #expect(devices.map { $0.title(among: devices) }
            == ["Screen 0001:0002 A", "Screen 0001:0002 B", "Hub"])
        let hub = USBDevice(vendor: 2, product: 3, serial: nil, name: "Hub")
        #expect(devices[2].title(among: devices + [hub]) == "Hub 0001:9a39")
    }

    /// There may be none, but macOS always has to tell.
    @Test func findsDevices() async throws {
        let devices = try #require(await USBDevice.connected())
        let output = Pipe()
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/sbin/ioreg")
        tool.arguments = ["-a", "-r", "-c", "IOUSBHostDevice", "-d", "1"]
        tool.standardOutput = output
        try tool.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        tool.waitUntilExit()
        try #require(tool.terminationStatus == 0)
        let list = data.isEmpty ? [] : try #require(try PropertyListSerialization
            .propertyList(from: data, format: nil) as? [[String: Any]])
        let expected = try list.map {
            USBDevice(vendor: try #require($0["idVendor"] as? Int),
                      product: try #require($0["idProduct"] as? Int),
                      serial: $0["kUSBSerialNumberString"] as? String,
                      name: $0["kUSBProductString"] as? String)
        }
        // Without the serial numbers in what a failure prints.
        let isSame = Set(devices) == Set(expected)
        #expect(isSame)
        #expect(Set(devices.map(\.name)) == Set(expected.map(\.name)))
    }

    private actor Ports {
        var devices: [USBDevice]?

        init(_ devices: [USBDevice]?) { self.devices = devices }

        func set(_ devices: [USBDevice]?) { self.devices = devices }
    }

    /// If the device is gone, only its name in the menu changes. If macOS stops
    /// to tell, there is one line more and all below it moves down.
    @Test(arguments: [true, false]) func tellsMissingDevice(isReadable: Bool) async throws {
        let suite = "ScreenTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        defaults.set(UUID().uuidString, forKey: "charger")
        let charger = Charger(radio: NoRadio(), defaults: defaults, timing: Charger.Timing())
        let screen = USBDevice(vendor: 1, product: 2, serial: "A", name: "Screen")
        let devices = Ports([screen])
        let thermostat = Thermostat(
            charger: charger, defaults: defaults,
            timing: Thermostat.Timing(interval: .milliseconds(10)),
            devices: { await devices.devices }) { NoThermometer() }
        thermostat.set(TemperatureRule(isOn: true, turnOnAt: 75, turnOffAt: 60,
                                       device: screen), for: .c1)
        let row = CGRect(x: 300, y: 203, width: 270, height: 32)
        let below = CGRect(x: 20, y: 315, width: 600, height: 200)
        try await draw("temperature-gone-\(isReadable)", height: 800, thermostat: thermostat,
                       TemperatureView(), then: Change(changed: [isReadable ? row : below],
                                                       same: [isReadable ? below : row]) {
            await devices.set(isReadable ? [] : nil)
            for _ in 0..<500 where thermostat.devices == [screen] {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(thermostat.devices == (isReadable ? [] : nil))
        })
    }

    /// Virtual machines have no sensors.
    @Test func readsTemperatureOrNothing() async {
        let thermometer = CPUThermometer()
        for _ in 0..<3 {
            if let temperature = await thermometer.temperature() {
                #expect((10...150).contains(temperature))
            }
        }
    }

    /// A laptop on some hours of most days, and a phone every night.
    private func log(until now: Date) -> PowerLog {
        var log = PowerLog()
        for step in stride(from: 400 * 144, through: 0, by: -1) {
            let date = now - Double(step) * 600
            let hour = Calendar.current.component(.hour, from: date)
            let day = Calendar.current.component(.day, from: date)
            var watts: [PortGroup: Double] = [:]
            if (9..<17).contains(hour), day % 7 != 0 { watts[.c1] = 96 / Double(hour % 4 + 1) }
            if (13..<15).contains(hour) { watts[.c2] = 45 }
            if hour == 20 { watts[.c3] = 27 }
            if hour > 21 { watts[.c4] = 18 }
            if hour < 3 { watts[.a] = 10 }
            if hour != 6 { log.add(watts, for: 600, at: date) }
        }
        return log
    }

    @Test func drawsHistory() async throws {
        let now = Date.now
        let log = log(until: now)
        for period in HistoryPeriod.allCases {
            try await draw("history-\(period)", HistoryContent(
                period: .constant(period), log: log, ports: PortGroup.allCases, now: now,
                canSave: true))
        }
        // The fourth of seven bars is in the middle, whatever the labels need.
        let pointer = ChartPointer()
        let bars = [140, 290, 440].map { CGRect(x: $0, y: 80, width: 12, height: 190) }
        let day = log.spans(of: .week, until: now)[3].dates.lowerBound
        let page = HistoryContent(period: .constant(.week), pointer: pointer, log: log,
                                  ports: PortGroup.allCases, now: now, canSave: true)
        try await draw("history-pointed", page, then: Change(
            changed: [bars[0], bars[2]], same: [bars[1]]) { pointer.start = day })
        try await draw("history-empty", HistoryContent(
            period: .constant(.day), log: PowerLog(), ports: ChargerModel.a2687.groups, now: now,
            canSave: false))
        let file = FileManager.default.temporaryDirectory.appending(path: "none-\(UUID())")
        try await draw("history", HistoryView(
            history: History(charger: Charger(radio: NoRadio()), file: file)))
    }

    @Test func namesAmounts() {
        let style = AmountStyle(unit: "Wh")
        let point = Locale.current.decimalSeparator ?? "."
        #expect(style.format(0) == "0\u{a0}Wh")
        #expect(style.format(0.256) == "0\(point)256\u{a0}Wh")
        #expect(style.format(97.26) == "97\(point)3\u{a0}Wh")
        #expect(style.format(999.4) == "999\u{a0}Wh")
        #expect(style.format(999.6) == "1\u{a0}kWh")
        #expect(style.format(1234) == "1\(point)23\u{a0}kWh")
    }

    @Test func drawsDisplay() async throws {
        var status = try status()
        try await draw("display", DisplayView(status: status))
        for (name, flags) in [("off", 0x00), ("style", 0xc2), ("other", 0x83), ("picture", 0x85)] {
            let picture = ClockPicture(imageAt: Self.icon)
            let id = (picture?.id ?? 0).littleEndianBytes
            let fields = Fields([0, 0xa2, 2, 1, UInt8(flags), 0xa3, 5, 3] + id + [0xa6, 2, 1, 1])
            status.clock = ClockDisplay(try #require(fields))
            if let picture { status.clock?.recognize(picture) }
            try await draw("display-\(name)", DisplayView(status: status))
        }
    }

    @Test(arguments: [
        ("off", Charger.State.off(.off)), ("not-allowed", .off(.notAllowed)),
        ("choosing", .choosing), ("waiting", .waiting), ("connecting", .connecting),
        ("confirming", .confirming(until: .now + 30)), ("late", .confirming(until: .now - 5)),
        ("not-confirmed", .failed(.notConfirmed)), ("not-understood", .failed(.notUnderstood)),
        ("not-ready", .off(.notReady)),
    ])
    func drawsConnection(_ name: String, _ state: Charger.State) async throws {
        try await drawConnection("connection-\(name)", state,
                                 FoundCharger(id: UUID(), name: "A2345_TEST"))
    }

    @Test(arguments: [
        ("signed-out", Charger.State.off(.signedOut)), ("choosing", .choosing),
        ("waiting", .waiting), ("reading", .ready),
    ])
    func drawsCloud(_ name: String, _ state: Charger.State) async throws {
        try await drawConnection("cloud-\(name)", state, isCloud: true,
                                 FoundCharger(id: UUID(), name: "My charger"))
    }

    @Test(arguments: ChargerModel.allCases)
    func drawsUnstableConnection(model: ChargerModel) async throws {
        try await drawConnection("connection-unstable-\(model)", .waiting, isUnstable: true,
                                 FoundCharger(id: UUID(), name: "TEST", model: model))
    }

    private func smallStatus() throws -> ChargerStatus {
        var writer = FieldWriter()
        for (tag, value) in [
            (0xa2, [0x46, 0x06]), (0xa4, [7]),
            (0xa5, [1, 0xe0, 0x2e, 0x98, 0x08, 0x67, 0x0a]),
            (0xa6, [1, 0x30, 0x11, 0x08, 0x07, 0x20, 0x03]), (0xa7, [0, 0, 0, 0, 0, 0, 0]),
            (0xa8, [4]), (0xa9, [80]),
            (0xac, [1, 0, 0x2c, 1, 0, 0, 0x2c, 1, 0, 0, 3, 0]),
            (0xad, [1, 1, 0x10, 0x0e, 0, 0, 0x20, 0x03, 0, 0, 3, 0]),
            (0xae, [0, 0, 0x2c, 1, 0, 0, 0x2c, 1, 0, 0, 3, 0]),
            (0xb4, [0xac, 0x05, 0, 0, 0xe8, 0x04, 0, 0, 0xfa, 0xff, 0xfb, 0xff]),
        ] as [(UInt8, [UInt8])] {
            writer.typed(tag, value)
        }
        let fields = try #require(Fields([0] + writer.bytes))
        return try #require(ChargerStatus(fields, from: .a2687))
    }

    @Test func drawsSmallCharger() async throws {
        let model = ChargerModel.a2687
        let status = try smallStatus()
        let control = try #require(status.controls[.c2])
        #expect(status.problems == ["The charger reports error 7."])
        try await draw("small-window", model: model, StatusView(status: status))
        try await draw("small-display", model: model, DisplayView(status: status))
        try await draw("small-temperature", model: model, TemperatureView())
        try await draw("small-times", model: model,
                       TimesView(group: .c2, control: control, hasSchedules: false))
        try await draw("small-sign-in", height: 420, model: model, SignInView())
    }

    @Test(arguments: [
        ("choosing", Charger.State.choosing), ("confirming", .confirming(until: .now + 30)),
        ("not-confirmed", .failed(.notConfirmed)), ("not-understood", .failed(.notUnderstood)),
    ])
    func drawsConnectionOfSmallCharger(_ name: String, _ state: Charger.State) async throws {
        try await drawConnection("small-\(name)", state,
                                 FoundCharger(id: UUID(), name: "ASTEST", model: .a2687))
    }
}

@Suite struct ScheduleTests {
    @Test func countsDaysFromMonday() {
        #expect(Set(Weekdays.week) == Set(0..<7))
        #expect(Weekdays.name(of: 0) == Calendar.current.shortStandaloneWeekdaySymbols[1])
        #expect(Weekdays.name(of: 6) == Calendar.current.shortStandaloneWeekdaySymbols[0])
        var schedule = Schedule.unset(hour: 7)
        schedule.days[0] = true
        schedule.days[6] = true
        #expect(schedule.days == 0x41)
        schedule.days[0] = false
        #expect(schedule.days == 0x40)
    }

    @Test func findsCollisions() {
        let weekdays = Schedule(isOn: true, hour: 7, minute: 30, days: 0x1f)
        var other = Schedule(isOn: true, hour: 7, minute: 30, days: 0x60)
        #expect(!weekdays.collides(with: other))
        other.days = 0x10
        #expect(weekdays.collides(with: other))
        other.days = 0
        #expect(weekdays.collides(with: other))
        other.isOn = false
        #expect(!weekdays.collides(with: other))
        #expect(!weekdays.collides(with: Schedule(isOn: true, hour: 7, minute: 31, days: 0x1f)))
    }

    @Test func keepsTime() {
        var schedule = Schedule.unset(hour: 7)
        for hour: UInt8 in 0..<24 {
            for minute: UInt8 in 0..<60 {
                let time = TimeOfDay(hour: hour, minute: minute)
                schedule.time.date = time.date
                #expect(schedule.time == time)
            }
        }
    }
}
