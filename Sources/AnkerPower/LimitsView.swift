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

/// The limits of the custom mode, which the charger only takes all at once.
struct LimitsSection: View {
    /// Those of the charger.
    let limits: CustomLimits
    /// Nil while the user has not changed any.
    @Binding var draft: LimitsDraft?
    @Binding var saved: SavedLimits
    let apply: (CustomLimits) -> Void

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
                Text("\(shown.limits.total) of \(CustomLimits.maximumTotal) W")
                    .foregroundStyle(
                        shown.limits.total > CustomLimits.maximumTotal ? .red : .secondary)
                    .monospacedDigit()
            }
            Toggle(isOn: editing.endsByItself) {
                Text("Leave these limits when a port set to off is used")
                Text("The charger then returns to the mode it had before.")
            }
            HStack {
                SaveButton(limits: shown.limits, saved: $saved)
                Spacer()
                Button("Revert") { draft = nil }
                    .disabled(shown.limits == limits)
                Button("Apply") { apply(shown.limits) }
                    .disabled(shown.limits == limits || !shown.limits.isValid)
            }
        }
    }

    private var shown: LimitsDraft { draft ?? LimitsDraft(limits) }
    private var editing: Binding<LimitsDraft> { Binding { shown } set: { draft = $0 } }

    /// The allowed limits have a gap after zero, so this moves over their
    /// positions.
    private func slider(for group: PortGroup) -> some View {
        let choices = group.allowedWatts
        let watts = shown[watts: group]
        let position = Binding {
            Double(choices.lastIndex { $0 <= watts } ?? 0)
        } set: {
            let choice = min(max(Int($0.rounded()), 0), choices.count - 1)
            editing.wrappedValue[watts: group] = choices[choice]
        }
        return HStack {
            Slider(value: position, in: 0...Double(choices.count - 1))
                .frame(minWidth: 160)
                .accessibilityLabel(group.name)
            Text(CustomLimits.name(of: watts))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
            if !limits.protocols.isEmpty {
                ProtocolsButton(group: group, draft: editing)
            }
        }
    }

    private func choice(for group: PortGroup) -> some View {
        Picker(group.name, selection: editing[watts: group]) {
            ForEach(group.allowedWatts, id: \.self) { watts in
                Text(CustomLimits.name(of: watts))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// Asks for a name and saves the limits under it.
private struct SaveButton: View {
    @State private var isOpen = false
    @State private var name = ""
    let limits: CustomLimits
    @Binding var saved: SavedLimits

    var body: some View {
        Button("Save As\u{2026}") {
            name = ""
            isOpen = true
        }
        .disabled(!limits.isValid)
        .popover(isPresented: $isOpen) {
            Form {
                Section {
                    TextField("Name", text: $name)
                    HStack {
                        Spacer()
                        Button("Save") {
                            saved[trimmed] = limits
                            isOpen = false
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(trimmed.isEmpty)
                    }
                } footer: {
                    if saved[trimmed] != nil {
                        Text("Replaces the limits you saved under this name.")
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 320)
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct SavedLimitsSection: View {
    @Binding var saved: SavedLimits
    /// Those of the charger.
    let limits: CustomLimits
    let isInUse: Bool
    let use: (CustomLimits) -> Void

    var body: some View {
        Section("Saved limits") {
            ForEach(saved.names, id: \.self) { name in
                if let choice = saved[name]?.adapted(to: limits) {
                    LabeledContent {
                        if isInUse, choice == limits {
                            Text("In use")
                        } else {
                            Button("Use") { use(choice) }
                                .accessibilityLabel("Use \(name)")
                                .disabled(!choice.isValid)
                        }
                        DeleteButton(name: name) { saved[name] = nil }
                    } label: {
                        Text(name)
                        Text(choice.summary)
                    }
                }
            }
        }
    }
}

private struct DeleteButton: View {
    @State private var isAsking = false
    let name: String
    let delete: () -> Void

    var body: some View {
        Button("Delete \(name)", systemImage: "trash") { isAsking = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Delete")
            .confirmationDialog("Delete the saved limits \u{201c}\(name)\u{201d}?",
                                isPresented: $isAsking) {
                Button("Delete", role: .destructive, action: delete)
            }
    }
}

private struct ProtocolsButton: View {
    @State private var isOpen = false
    let group: PortGroup
    @Binding var draft: LimitsDraft

    var body: some View {
        Button("Protocols of \(group.name)", systemImage: "gearshape") { isOpen = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Fast charging protocols")
            .disabled(draft[watts: group] == 0)
            .popover(isPresented: $isOpen) {
                ProtocolsView(group: group, draft: $draft)
            }
    }
}

struct ProtocolsView: View {
    let group: PortGroup
    @Binding var draft: LimitsDraft

    var body: some View {
        Form {
            Section {
                ForEach(choices, id: \.self) { choice in
                    Toggle(isOn: $draft[choice, group]) {
                        Text(choice.name)
                        Text(choice.advice)
                    }
                    .disabled(!draft[choice, group] && !draft.limits.allows(choice, for: group))
                }
            } header: {
                Text("Fast charging protocols of \(group.name)")
            } footer: {
                if available.isSuperset(of: .sharingRoom) {
                    Text("""
                        Only \(ChargingProtocols.maximumSharingRoom) of PD 12 V and the PPS \
                        ranges can be on.
                        """)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }

    private var available: ChargingProtocols {
        .available(at: draft[watts: group])
    }

    /// Also those that are on without being available, to turn them off.
    private var choices: [ChargingProtocols] {
        ChargingProtocols.all.filter { available.contains($0) || draft[$0, group] }
    }
}
