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
    /// May lack the readings.
    let settings: ChargerStatus
    /// Tells the status with the readings. Only the small views that show them
    /// ask for it, so that nothing else is drawn again with each of them.
    let live: () -> ChargerStatus

    var body: some View {
        Form {
            Section {
                TotalGauge(live: live)
            }
            ForEach(settings.model.groups, id: \.self) { group in
                if let control = settings.controls[group] {
                    Section {
                        PortRow(group: group, control: control,
                                hasSchedules: settings.model.hasSchedules, live: live)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct TotalGauge: View {
    let live: () -> ChargerStatus

    var body: some View {
        let status = live()
        let maximumWatts = Double(status.model.maximumWatts)
        Gauge(value: min(status.watts, maximumWatts), in: 0...maximumWatts) {
            LabeledContent("Total") {
                Text(status.watts, format: .watts()).monospacedDigit()
            }
            .font(.headline)
        }
    }
}

private struct PortRow: View {
    @Environment(Thermostat.self) private var thermostat
    @Environment(Names.self) private var names
    let group: PortGroup
    let control: PortControl
    let hasSchedules: Bool
    let live: () -> ChargerStatus

    var body: some View {
        HStack(spacing: 12) {
            LiveIcon(group: group, live: live)
            VStack(alignment: .leading, spacing: 2) {
                Text(names.title(of: group)).font(.headline)
                ForEach(group.ports, id: \.self) { port in
                    PortDetails(port: port, isOn: control.isOn, live: live)
                }
                ForEach(times, id: \.self) { time in
                    Label(time, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if rule.isOn, rule.isValid {
                    Label(thermostat.isUnreadable ? "CPU temperature not available"
                              : thermostat.summary(for: group),
                          systemImage: "thermometer.medium")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            LiveWatts(group: group, live: live)
            PortButtons(group: group, control: control, hasSchedules: hasSchedules)
        }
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

/// Green while the port delivers power.
private struct LiveIcon: View {
    let group: PortGroup
    let live: () -> ChargerStatus

    var body: some View {
        PortIcon(group: group)
            .foregroundStyle(live().watts(of: group) > 0 ? .green : .secondary)
            .accessibilityHidden(true)
    }
}

private struct LiveWatts: View {
    let group: PortGroup
    let live: () -> ChargerStatus

    var body: some View {
        let watts = live().watts(of: group)
        Text(watts, format: .watts())
            .font(.title2)
            .monospacedDigit()
            .foregroundStyle(watts > 0 ? .primary : .tertiary)
    }
}

/// What is connected to a port, and what it gets.
private struct PortDetails: View {
    @Environment(Charger.self) private var charger
    let port: ChargerPort
    let isOn: Bool
    let live: () -> ChargerStatus

    var body: some View {
        Text(details)
            .font(.callout)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private var details: String {
        let isShared = port.group.ports.count > 1
        let prefix = isShared ? "\(port.name): " : ""
        guard !charger.isSwitching(port.group) else { return prefix + "waiting for the charger" }
        guard isOn else { return prefix + "off" }
        let status = live()
        guard let reading = status.readings[port], reading.isActive else {
            return prefix + "nothing connected"
        }
        let watts = isShared ? reading.watts.formatted(.watts()) : nil
        let values = [status.device(on: port), watts, reading.volts.formatted(.volts),
                      reading.amperes.formatted(.amperes)]
        return prefix + values.compactMap(\.self).joined(separator: " \u{b7} ")
    }
}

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
