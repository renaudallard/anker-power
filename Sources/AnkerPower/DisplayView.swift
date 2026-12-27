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

struct DisplayView: View {
    @Environment(Charger.self) private var charger
    /// Where the slider is until the charger is told.
    @State private var chosen: Double?
    @State private var isDragging = false
    let status: ChargerStatus

    var body: some View {
        Form {
            Section {
                settings
            }
            if let clock = status.clock {
                Section("Clock") {
                    ClockSettings(clock: clock,
                                  takesPictures: status.takesPictures && !charger.isCloud)
                    if clock.isOn, let hours = status.clockHours {
                        ClockHoursSettings(hours: hours)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var settings: some View {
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
                ForEach(status.model.screenTimeouts, id: \.self) { Text($0.name) }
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

    private func setBrightness() {
        guard let chosen else { return }
        charger.perform(.setBrightness(Int(chosen)))
        self.chosen = nil
    }

    private var range: ClosedRange<Double> {
        let range = status.model.brightnessRange
        return Double(range.lowerBound)...Double(range.upperBound)
    }
}

private struct ClockSettings: View {
    @Environment(Charger.self) private var charger
    /// Prepares the picture the user chose last.
    @State private var reading: Task<Void, Never>?
    let clock: ClockDisplay
    let takesPictures: Bool

    var body: some View {
        Toggle(isOn: Binding { clock.isOn } set: { set(isOn: $0, clock.face) }) {
            Text("Show a clock")
            Text("It appears when the display turns off.")
        }
        if clock.isOn {
            Picker(selection: Binding { clock.face } set: { set(isOn: true, $0) }) {
                ForEach(faces, id: \.self) { Text($0.name) }
            } label: {
                Text("Style")
                if case .other = clock.face {
                    Text("If you choose another one, this app cannot bring it back.")
                }
            }
            if takesPictures { PictureSettings(reading: $reading) }
            if clock.face.isPicture, let showsTime = clock.showsTime {
                Toggle("Show the time on the picture", isOn: Binding { showsTime } set: {
                    charger.perform(.setTimeOnPicture($0))
                })
            }
            Toggle(isOn: Binding { clock.showsHolidays } set: {
                charger.perform(.setHolidayPictures($0))
            }) {
                Text("Holiday pictures")
                Text("Shows a festive one during the holidays.")
            }
        }
    }

    private func set(isOn: Bool, _ face: ClockFace) {
        reading?.cancel()
        charger.perform(.setClock(isOn: isOn, face))
    }

    private var faces: [ClockFace] {
        var faces = ClockFace.styles
        if takesPictures, let picture = charger.picture { faces.append(.picture(id: picture.id)) }
        return faces.contains(clock.face) ? faces : faces + [clock.face]
    }
}

private struct PictureSettings: View {
    @Environment(Charger.self) private var charger
    @State private var isChoosing = false
    @State private var isUnreadable = false
    @Binding var reading: Task<Void, Never>?

    var body: some View {
        LabeledContent {
            if let progress = charger.pictureProgress {
                ProgressView(value: progress).frame(width: 120)
            } else {
                if let image = charger.picture.flatMap({ NSImage(data: Data($0.jpeg)) }) {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: 96, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .accessibilityHidden(true)
                }
                Button("Choose\u{2026}") { isChoosing = true }
            }
        } label: {
            Text("Your picture")
            Text("It is sent over Bluetooth, which takes a while.")
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image]) { choice in
            reading?.cancel()
            reading = Task { await use(choice) }
        }
        .alert("The app cannot read this picture", isPresented: $isUnreadable) {}
    }

    private func use(_ choice: Result<URL, any Error>) async {
        let id = charger.id
        let picture = await Task.detached {
            (try? choice.get()).flatMap { ClockPicture(imageAt: $0) }
        }.value
        // The user may have chosen something else meanwhile, or another charger.
        guard !Task.isCancelled, charger.id == id else { return }
        guard let picture else {
            isUnreadable = true
            return
        }
        charger.picture = picture
        // The charger can show it without, but not get it again later.
        try? picture.save(to: ClockPicture.file)
        charger.perform(.setClock(isOn: true, .picture(id: picture.id)))
    }
}

private struct ClockHoursSettings: View {
    @Environment(Charger.self) private var charger
    /// Nil while the user has not changed any.
    @State private var draft: ClockHours?
    /// Those of the charger.
    let hours: ClockHours

    var body: some View {
        DatePicker("From", selection: editing.start.date, displayedComponents: .hourAndMinute)
            .onChange(of: hours) { before, after in
                // Follow the charger, unless the user is in the middle of a change.
                if draft == before || draft == after { draft = nil }
            }
        DatePicker("Until", selection: editing.end.date, displayedComponents: .hourAndMinute)
        DaysPicker(days: editing.days)
        if shown != hours {
            HStack {
                if shown.days.isEmpty {
                    Text("Choose at least one day.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Revert") { draft = nil }
                Button("Apply") {
                    charger.perform(.setClockHours(shown))
                    draft = nil
                }
                .disabled(shown.days.isEmpty)
            }
        }
    }

    private var shown: ClockHours { draft ?? hours }
    private var editing: Binding<ClockHours> { Binding { shown } set: { draft = $0 } }
}
