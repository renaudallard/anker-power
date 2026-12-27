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

struct PortsView: View {
    let status: ChargerStatus

    var body: some View {
        let maximumWatts = Double(status.model.maximumWatts)
        Form {
            Section {
                Gauge(value: min(status.watts, maximumWatts), in: 0...maximumWatts) {
                    LabeledContent("Total") {
                        Text(status.watts, format: .watts()).monospacedDigit()
                    }
                    .font(.headline)
                }
            }
            ForEach(status.model.groups, id: \.self) { group in
                if let control = status.controls[group] {
                    Section {
                        PortRow(group: group, control: control, status: status)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PortRow: View {
    @Environment(Charger.self) private var charger
    @Environment(Thermostat.self) private var thermostat
    @Environment(Names.self) private var names
    let group: PortGroup
    let control: PortControl
    let status: ChargerStatus

    var body: some View {
        HStack(spacing: 12) {
            PortIcon(group: group)
                .foregroundStyle(status.watts(of: group) > 0 ? .green : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(names.title(of: group)).font(.headline)
                ForEach(group.ports, id: \.self) { port in
                    Text(details(of: port))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ForEach(times, id: \.self) { time in
                    Label(time, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if rule.isOn, rule.isValid {
                    Label(thermostat.isUnreadable ? "CPU temperature not available" : rule.summary,
                          systemImage: "thermometer.medium")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(status.watts(of: group), format: .watts())
                .font(.title2)
                .monospacedDigit()
                .foregroundStyle(status.watts(of: group) > 0 ? .primary : .tertiary)
            PortButtons(group: group, control: control, hasSchedules: status.model.hasSchedules)
        }
    }

    private func details(of port: ChargerPort) -> String {
        let prefix = group.ports.count > 1 ? "\(port.name): " : ""
        guard !charger.isSwitching(group) else { return prefix + "waiting for the charger" }
        guard control.isOn else { return prefix + "off" }
        guard let reading = status.readings[port], reading.isActive else {
            return prefix + "nothing connected"
        }
        let watts = group.ports.count > 1 ? reading.watts.formatted(.watts()) : nil
        let values = [status.device(on: port), watts, reading.volts.formatted(.volts),
                      reading.amperes.formatted(.amperes)]
        return prefix + values.compactMap(\.self).joined(separator: " \u{b7} ")
    }

    private var rule: TemperatureRule { thermostat.rule(for: group) }

    private var times: [String] {
        var times: [String] = []
        if control.timerIsOn {
            times.append("Off in \(control.timeLeft)")
        }
        if let schedule = control.turnOn, schedule.isOn {
            times.append("On at \(schedule.summary)")
        }
        if let schedule = control.turnOff, schedule.isOn {
            times.append("Off at \(schedule.summary)")
        }
        return times
    }
}

/// Apart from the readings, so that they need not be drawn again with them.
private struct PortButtons: View {
    @Environment(Charger.self) private var charger
    @State private var showsTimes = false
    let group: PortGroup
    let control: PortControl
    let hasSchedules: Bool

    var body: some View {
        Button("Name and times of \(group.name)", systemImage: "clock") { showsTimes = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(hasSchedules ? "Timer, schedule and name" : "Timer and name")
            .popover(isPresented: $showsTimes) {
                TimesView(group: group, control: control, hasSchedules: hasSchedules)
            }
        Toggle(group.name, isOn: Binding { control.isOn } set: {
            charger.perform(.switchPort(group, on: $0))
        })
        .labelsHidden()
        .toggleStyle(.switch)
    }
}
