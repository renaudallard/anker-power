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

struct DisplayView: View {
    @Environment(Charger.self) private var charger
    /// Where the slider is until the charger is told.
    @State private var chosen: Double?
    @State private var isDragging = false
    let status: ChargerStatus

    var body: some View {
        Form {
            if let brightness = status.brightness {
                Slider(value: Binding { chosen ?? Double(brightness) } set: {
                    chosen = $0
                    if !isDragging { setBrightness() }
                }, in: range, step: Double(Command.brightnessStep)) {
                    Text("Brightness")
                } onEditingChanged: {
                    isDragging = $0
                    if !isDragging { setBrightness() }
                }
            }
            if let timeout = status.screenTimeout {
                Picker(selection: Binding { timeout } set: {
                    charger.perform(.setScreenTimeout($0))
                }) {
                    ForEach(ScreenTimeout.allCases, id: \.self) { Text($0.name) }
                } label: {
                    Text("Turn the display off")
                    if timeout == .never {
                        Text("The charger then lowers the brightness by itself.")
                    }
                }
            }
            if let uses24Hours = status.uses24Hours {
                Toggle("24-hour clock", isOn: Binding { uses24Hours } set: {
                    charger.perform(.set24Hours($0))
                })
            }
            if let isReversed = status.knobIsReversed {
                Toggle("Reverse the dial", isOn: Binding { isReversed } set: {
                    charger.perform(.setKnobReversed($0))
                })
            }
        }
        .formStyle(.grouped)
    }

    private func setBrightness() {
        guard let chosen else { return }
        charger.perform(.setBrightness(Int(chosen)))
        self.chosen = nil
    }

    private var range: ClosedRange<Double> {
        Double(Command.brightnessRange.lowerBound)...Double(Command.brightnessRange.upperBound)
    }
}
