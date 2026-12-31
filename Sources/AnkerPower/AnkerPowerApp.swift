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
import ChargerKit
import SwiftUI

@main
struct AnkerPowerApp: App {
    static let windowID = "charger"
    static let historyID = "history"
    /// Leaves room for all tabs, the button and the menu in the toolbar.
    static let windowWidth = 640.0
    /// For what the app keeps besides its settings.
    nonisolated static let folder = URL.applicationSupportDirectory
        .appending(path: "com.renaudallard.anker-power")

    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var route: Route
    @State private var charger: Charger
    @State private var thermostat: Thermostat
    @State private var history: History
    @State private var names: Names
    @State private var updates: Updates

    init() {
        let route = Route()
        _route = State(initialValue: route)
        let charger = route.charger
        charger.picture = ClockPicture(savedAt: ClockPicture.file)
        _charger = State(initialValue: charger)
        _thermostat = State(initialValue: Thermostat(
            charger: charger, devices: USBDevice.connected) { CPUThermometer() })
        let history = History(charger: charger, file: Self.folder.appending(path: "history.json"))
        _history = State(initialValue: history)
        _names = State(initialValue: Names(charger: charger))
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated { history.save() }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        let updates = Updates(current: version as? String ?? "")
        _updates = State(initialValue: updates)
        Task { await updates.run() }
    }

    var body: some Scene {
        Window("Anker Power", id: Self.windowID) {
            ContentView()
                .environment(route)
                .environment(charger)
                .environment(thermostat)
                .environment(updates)
                .environment(names)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: Self.windowWidth, height: 620)

        Window("Power History", id: Self.historyID) {
            HistoryView(history: history)
                .environment(names)
                .windowFrame(minWidth: 480)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: Self.windowWidth, height: 620)

        MenuBarExtra {
            MenuContent()
                .environment(charger)
                .environment(updates)
                .environment(names)
        } label: {
            MenuBarLabel(charger: charger)
        }
    }
}

private enum HelpPage: CaseIterable {
    case app, manual, support

    var name: String {
        switch self {
        case .app: "Anker Power Help"
        case .manual: "Manual of the Charger"
        case .support: "Anker Support"
        }
    }

    func url(for model: ChargerModel) -> URL {
        switch self {
        case .app: URL(string: "https://github.com/renaudallard/anker-power#usage")!
        case .manual: model.manual
        case .support: URL(string: "https://support.anker.com")!
        }
    }
}

extension View {
    /// Without a largest size macOS measures the whole page after each change to
    /// find out how small the window can be.
    func windowFrame(minWidth: Double) -> some View {
        frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
    }
}

/// Keeps the app working in the menu bar, where it has its only icon.
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var activity: (any NSObjectProtocol)?

    /// macOS slows down programs without a window, and the charger only stays
    /// connected if it is asked for its status in time.
    func applicationDidFinishLaunching(_ notification: Notification) {
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Connected to the charger")
        // There is no icon in the Dock to bring the window to the front.
        NSApplication.shared.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// A view of its own, or else each reading updates the whole app.
private struct MenuBarLabel: View {
    let charger: Charger

    var body: some View {
        Image(systemName: "bolt.fill")
        if charger.state == .ready, let status = charger.calmStatus {
            Text(status.watts.formatted(.watts(digits: 0)))
        }
    }
}

private struct MenuContent: View {
    @Environment(Charger.self) private var charger
    @Environment(Updates.self) private var updates
    @Environment(Names.self) private var names
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if charger.state == .ready, let status = charger.calmStatus {
            ForEach(status.model.groups, id: \.self) { group in
                if let control = status.controls[group] {
                    // The readings may be older than the switch.
                    let watts = control.isOn ? status.watts(of: group) : 0
                    let state = charger.isSwitching(group)
                        ? "waiting" : watts.formatted(.watts())
                    Toggle("\(names.title(of: group))   \(state)",
                           isOn: Binding { control.isOn } set: {
                               charger.perform(.switchPort(group, on: $0))
                           })
                }
            }
            .disabled(status.isUpdating)
        } else {
            Text("Not connected")
        }
        switch charger.trouble {
        case .refused: Text("The charger refused the last change")
        case .lost: Text("The last change may not have reached the charger")
        case .noPicture: Text("The charger did not take the picture")
        case nil: EmptyView()
        }
        Divider()
        Button("Open Anker Power") { open(AnkerPowerApp.windowID) }
        Button("Power History") { open(AnkerPowerApp.historyID) }
        if let version = updates.newer {
            update(to: version)
        }
        Menu("Help") {
            ForEach(HelpPage.allCases, id: \.self) { page in
                Button(page.name) { NSWorkspace.shared.open(page.url(for: charger.model)) }
            }
            Divider()
            Button("About Anker Power") {
                NSApplication.shared.activate()
                NSApplication.shared.orderFrontStandardAboutPanel(nil)
            }
        }
        Button("Quit") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    @ViewBuilder private func update(to version: String) -> some View {
        switch updates.progress {
        case .installing:
            Text("Installing Version \(version)")
        case .installed:
            Button("Restart to Use Version \(version)") { updates.restart() }
        case .none, .failed:
            let isFailed = updates.progress != .none
            if isFailed { Text("Version \(version) could not be installed") }
            if updates.canInstall {
                Button("Update to Version \(version)") { updates.update() }
            }
            if isFailed || !updates.canInstall {
                Button("Download Version \(version)") { NSWorkspace.shared.open(Updates.page) }
            }
        }
    }

    private func open(_ window: String) {
        openWindow(id: window)
        NSApplication.shared.activate()
    }
}
