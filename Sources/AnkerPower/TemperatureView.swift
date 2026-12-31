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

struct TemperatureView: View {
    @Environment(Charger.self) private var charger
    @Environment(Thermostat.self) private var thermostat

    var body: some View {
        Form {
            Section {
                LabeledContent("CPU temperature") {
                    Text(temperature).monospacedDigit()
                }
            } footer: {
                Text("""
                    Ports can turn on and off by the temperature of this Mac, as long as \
                    this app runs and is connected to the charger.
                    """)
            }
            ForEach(charger.model.groups, id: \.self) { group in
                Section {
                    RuleRows(group: group, rule: thermostat.rule(for: group))
                }
            }
        }
        .formStyle(.grouped)
        .task { await thermostat.measure() }
    }

    private var temperature: String {
        if let temperature = thermostat.temperature {
            Int(temperature.rounded()).degrees
        } else {
            thermostat.isUnreadable ? "Not available on this Mac" : "Measuring"
        }
    }
}

private struct RuleRows: View {
    @Environment(Thermostat.self) private var thermostat
    let group: PortGroup
    let rule: TemperatureRule

    var body: some View {
        Toggle(isOn: binding(\.isOn)) {
            PortLabel(group: group)
        }
        if rule.isOn {
            picker("Turn on at", binding(\.turnOnAt))
            if rule.turnOnAt != nil { devicePicker }
            picker("Turn off at", binding(\.turnOffAt))
            Text(thermostat.summary(for: group))
                .font(.callout)
                .foregroundStyle(.secondary)
            if rule.turnOnAt != nil, thermostat.areDevicesUnreadable {
                Text(rule.unreadableDevices)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var devicePicker: some View {
        let connected = thermostat.devices ?? []
        let missing = rule.device.flatMap { connected.contains($0) ? nil : $0 }
        let devices = connected + [missing].compactMap(\.self)
        return Picker("Turn on only with", selection: binding(\.device)) {
            Text("Any or no device").tag(USBDevice?.none)
            ForEach(devices, id: \.self) { device in
                let isMissing = device == missing && thermostat.devices != nil
                Text((isMissing ? "Not connected: " : "") + device.title(among: devices))
                    .tag(USBDevice?.some(device))
            }
        }
    }

    private func picker(_ title: String, _ temperature: Binding<Int?>) -> some View {
        Picker(title, selection: temperature) {
            Text("Never").tag(Int?.none)
            ForEach(TemperatureRule.choices, id: \.self) { Text($0.degrees).tag(Int?.some($0)) }
        }
    }

    private func binding<Value>(_ part: WritableKeyPath<TemperatureRule, Value>) -> Binding<Value> {
        Binding {
            rule[keyPath: part]
        } set: {
            var changed = thermostat.rule(for: group)
            changed[keyPath: part] = $0
            thermostat.set(changed, for: group)
        }
    }
}
