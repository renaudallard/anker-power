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

struct ChargingView: View {
    @Environment(Charger.self) private var charger
    /// Waits for the user to agree, as it interrupts the power.
    @State private var pending: Command?
    let status: ChargerStatus

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: mode) {
                    ForEach(modes, id: \.self) { Text($0.name).tag(Optional($0)) }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                if let mode = mode.wrappedValue {
                    Text(mode.explanation)
                }
            }
            if status.mode == .priority {
                priority
            }
            if status.mode == .custom, let limits = status.limits {
                LimitsSection(limits: limits) { pending = .setLimits($0) }
            }
            Section {
                if let isOn = status.maximumCompatibility {
                    Toggle(isOn: Binding { isOn } set: {
                        if $0, status.identifiesDevices == true {
                            charger.perform(.setIdentification(false))
                        }
                        charger.perform(.setMaximumCompatibility($0))
                    }) {
                        Text("Maximum compatibility")
                        Text("May charge the batteries of some drones faster.")
                    }
                }
                if let isOn = status.identifiesDevices {
                    Toggle(isOn: Binding { isOn } set: {
                        if $0, status.maximumCompatibility == true {
                            charger.perform(.setMaximumCompatibility(false))
                        }
                        charger.perform(.setIdentification($0))
                    }) {
                        Text("Identify devices")
                        Text("""
                            Shows on the charger what is connected. Turn it off if a device \
                            has trouble charging.
                            """)
                    }
                }
            } footer: {
                if status.maximumCompatibility != nil, status.identifiesDevices != nil {
                    Text("Only one of these can be on.")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Interrupt charging?", isPresented: isAsking, presenting: pending) {
            command in
            Button("Change") { charger.perform(command) }
        } message: { command in
            Text(Self.warning(about: command))
        }
    }

    private static func warning(about command: Command) -> String {
        let warning = "All ports lose power for a few seconds when the charger changes this."
        guard case .setLimits(let limits) = command else { return warning }
        return warning + " New limits: \(limits.summary)."
    }

    private var modes: [ChargingMode] {
        ChargingMode.allCases.filter {
            $0 != .custom || status.mode == .custom || status.limits?.isValid == true
        }
    }

    private var mode: Binding<ChargingMode?> {
        Binding {
            switch pending {
            case .setMode(let mode): mode
            case .setLimits: .custom
            default: status.mode
            }
        } set: { mode in
            guard let mode, mode != status.mode else { return }
            if mode == .custom {
                pending = status.limits.map(Command.setLimits)
            } else {
                pending = .setMode(mode)
            }
        }
    }

    private var isAsking: Binding<Bool> {
        Binding { pending != nil } set: { if !$0 { pending = nil } }
    }

    private var priority: some View {
        let groups = PortGroup.allCases.filter(\.isUSBC)
        let chosen = Set(groups.filter { status.controls[$0]?.hasPriority == true })
        return Section("Ports served first") {
            ForEach(groups, id: \.self) { group in
                Toggle(isOn: Binding { chosen.contains(group) } set: {
                    charger.perform(.setPriority($0 ? chosen.union([group])
                                                    : chosen.subtracting([group])))
                }) {
                    PortLabel(group: group)
                }
                .disabled(!chosen.contains(group) && chosen.count >= Command.maximumPriorityPorts)
            }
        }
    }
}

private struct LimitsSection: View {
    @State private var draft: CustomLimits
    private let limits: CustomLimits
    private let apply: (CustomLimits) -> Void

    init(limits: CustomLimits, apply: @escaping (CustomLimits) -> Void) {
        self.limits = limits
        self.apply = apply
        _draft = State(initialValue: limits)
    }

    var body: some View {
        Section("Limits") {
            ForEach(PortGroup.allCases, id: \.self) { group in
                LabeledContent {
                    if group.isUSBC {
                        slider(for: group)
                    } else {
                        choice(for: group)
                    }
                } label: {
                    PortLabel(group: group)
                }
            }
            LabeledContent("Total") {
                Text("\(draft.total) of \(CustomLimits.maximumTotal) W")
                    .foregroundStyle(draft.total > CustomLimits.maximumTotal ? .red : .secondary)
                    .monospacedDigit()
            }
            HStack {
                Spacer()
                Button("Revert") { draft = limits }
                    .disabled(draft == limits)
                Button("Apply") { apply(draft) }
                    .disabled(draft == limits || !draft.isValid)
            }
        }
        .onChange(of: limits) { before, after in
            // Follow the charger, unless the user is in the middle of a change.
            if draft == before { draft = after }
        }
    }

    /// The allowed limits have a gap after zero, so this moves over their
    /// positions.
    private func slider(for group: PortGroup) -> some View {
        let choices = group.allowedWatts
        let watts = draft.watts[group] ?? 0
        let position = Binding {
            Double(choices.lastIndex { $0 <= watts } ?? 0)
        } set: {
            let choice = choices[min(max(Int($0.rounded()), 0), choices.count - 1)]
            draft.set(choice, for: group, replacing: limits)
        }
        return HStack {
            Slider(value: position, in: 0...Double(choices.count - 1))
                .frame(minWidth: 160)
                .accessibilityLabel(group.name)
            Text(CustomLimits.name(of: watts))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func choice(for group: PortGroup) -> some View {
        Picker(group.name, selection: Binding {
            draft.watts[group] ?? 0
        } set: {
            draft.set($0, for: group, replacing: limits)
        }) {
            ForEach(group.allowedWatts, id: \.self) { watts in
                Text(CustomLimits.name(of: watts))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}
