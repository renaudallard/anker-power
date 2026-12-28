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
import SwiftUI

struct ContentView: View {
    @Environment(Charger.self) private var charger
    @Environment(Updates.self) private var updates
    @Environment(Names.self) private var names
    @Environment(Route.self) private var route

    var body: some View {
        @Bindable var route = route
        VStack(spacing: 0) {
            if let version = updates.newer { UpdateBar(version: version) }
            if let status = charger.settings {
                StatusView(status: status)
            } else {
                ConnectionView(state: charger.state, found: charger.found,
                               isUnstable: charger.isUnstable)
                    .frame(maxHeight: .infinity)
                    .toolbar { HistoryButton() }
            }
        }
        .windowFrame(minWidth: AnkerPowerApp.windowWidth)
        .navigationTitle(charger.id.flatMap(names.name) ?? "Anker Power")
        .alert("The charger refused the change", isPresented: isTelling(.refused)) {}
        .alert("The connection broke, so the change may not have reached the charger",
               isPresented: isTelling(.lost)) {}
        .alert("The charger did not take the picture", isPresented: isTelling(.noPicture)) {}
        .onAppear { charger.trouble = nil }
        .sheet(isPresented: $route.isSigningIn, onDismiss: route.cancelSignIn) {
            SignInView().frame(width: 480, height: 420)
        }
    }

    private func isTelling(_ trouble: Charger.Trouble) -> Binding<Bool> {
        Binding {
            charger.trouble == trouble
        } set: {
            if !$0, charger.trouble == trouble { charger.trouble = nil }
        }
    }
}

private struct UpdateBar: View {
    let version: String
    @Environment(Updates.self) private var updates

    var body: some View {
        HStack(spacing: 12) {
            Label(text, systemImage: "arrow.down.circle")
            switch updates.progress {
            case .none:
                if updates.canInstall {
                    Button("Update") { updates.update() }
                } else {
                    download
                }
            case .installing:
                ProgressView().controlSize(.small)
            case .failed:
                Button("Try Again") { updates.update() }
                download
            case .installed:
                Button("Restart") { updates.restart() }
            }
        }
        .padding(8)
    }

    private var text: String {
        switch updates.progress {
        case .none: "Version \(version) is available."
        case .installing: "Installing version \(version)"
        case .failed(let reason): "Version \(version) could not be installed. \(reason)"
        case .installed: "Version \(version) is installed."
        }
    }

    private var download: some View {
        Button("Download") { NSWorkspace.shared.open(Updates.page) }
    }
}

struct StatusView: View {
    @Environment(Charger.self) private var charger
    @Environment(Names.self) private var names
    @State private var isRenaming = false
    @State private var name = ""
    /// Without the readings, which would draw all of this again each second.
    let status: ChargerStatus

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notices, id: \.self) { notice in
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .padding(8)
            }
            TabView {
                Tab("Ports", systemImage: "powerplug") {
                    PortsView(settings: status) { [charger] in charger.status ?? status }
                }
                if status.model.hasChargingModes {
                    Tab("Charging", systemImage: "bolt") { ChargingView(status: status) }
                }
                Tab("Temperature", systemImage: "thermometer.medium") { TemperatureView() }
                Tab("Display", systemImage: "display") { DisplayView(status: status) }
            }
            .disabled(status.isUpdating || !isConnected)
        }
        .toolbar {
            HistoryButton()
            Menu("Charger", systemImage: "ellipsis") {
                if let name = charger.id.flatMap(names.name) { Text(name) }
                Text("Firmware \(status.firmware)")
                Button("Rename\u{2026}") {
                    name = names.current
                    isRenaming = true
                }
                AnotherChargerButton()
                Divider()
                RouteButton()
                AccountButton()
            }
        }
        .alert("Name of the charger", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Save") { names.current = name }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only this Mac knows it.")
        }
    }

    private var isConnected: Bool { charger.state == .ready }

    private var notices: [String] {
        (isConnected ? [] : ["The connection is lost. Trying again."])
            + status.problems
            + (status.isUpdating ? ["The charger is updating its firmware."] : [])
    }
}
