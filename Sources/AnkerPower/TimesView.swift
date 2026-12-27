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

/// The timer, the schedule and the name of a port.
struct TimesView: View {
    private static let durations: [Duration] = [
        .seconds(15 * 60), .seconds(30 * 60), .seconds(3600), .seconds(2 * 3600),
        .seconds(4 * 3600), .seconds(8 * 3600), .seconds(12 * 3600),
    ]

    @Environment(Charger.self) private var charger
    @Environment(Names.self) private var names
    @Environment(\.dismiss) private var dismiss
    private let group: PortGroup
    private let control: PortControl
    private let hasSchedules: Bool
    @State private var turnOn: Schedule
    @State private var turnOff: Schedule
    /// What the user started from, as the charger may change it meanwhile.
    @State private var original: (turnOn: Schedule, turnOff: Schedule)

    init(group: PortGroup, control: PortControl, hasSchedules: Bool) {
        self.group = group
        self.control = control
        self.hasSchedules = hasSchedules
        let turnOn = control.turnOn ?? .unset(hour: 7)
        let turnOff = control.turnOff ?? .unset(hour: 22)
        _turnOn = State(initialValue: turnOn)
        _turnOff = State(initialValue: turnOff)
        _original = State(initialValue: (turnOn, turnOff))
    }

    var body: some View {
        @Bindable var names = names
        Form {
            Section {
                TextField("Name of \(group.name)", text: $names[group])
            }
            Section("Timer") {
                if control.timerIsOn {
                    LabeledContent("Turns off in", value: control.timeLeft)
                    Button("Cancel Timer") {
                        charger.perform(.setTimer(group, on: false, seconds: control.timerSeconds))
                    }
                } else {
                    Menu("Turn Off After") {
                        ForEach(Self.durations, id: \.self) { duration in
                            Button(duration.formatted(.units(allowed: [.hours, .minutes],
                                                             width: .wide))) {
                                charger.perform(.setTimer(
                                    group, on: true, seconds: UInt32(duration.components.seconds)))
                            }
                        }
                    }
                    .disabled(!control.isOn)
                }
            }
            if hasSchedules { schedules }
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }

    @ViewBuilder private var schedules: some View {
        ScheduleSection(title: "Turn on by itself", schedule: $turnOn)
        ScheduleSection(title: "Turn off by itself", schedule: $turnOff)
        Section {
            HStack {
                Spacer()
                Button("Save Schedule", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(charger.state != .ready)
            }
        } footer: {
            if turnOn.collides(with: turnOff) {
                Text("The port turns on and off at the same time.")
            }
        }
    }

    private func save() {
        if turnOn != original.turnOn {
            charger.perform(.setSchedule(group, turnsOn: true, turnOn))
        }
        if turnOff != original.turnOff {
            charger.perform(.setSchedule(group, turnsOn: false, turnOff))
        }
        dismiss()
    }
}

private struct ScheduleSection: View {
    let title: String
    @Binding var schedule: Schedule

    var body: some View {
        Section {
            Toggle(title, isOn: $schedule.isOn)
            if schedule.isOn {
                DatePicker("Time", selection: $schedule.time.date,
                           displayedComponents: .hourAndMinute)
                DaysPicker(days: $schedule.days)
            }
        } footer: {
            if schedule.isOn, schedule.days.isEmpty {
                Text("Happens once, as no day is chosen.")
            }
        }
    }
}

struct DaysPicker: View {
    @Binding var days: Weekdays

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Weekdays.week, id: \.self) { day in
                Toggle(Weekdays.name(of: day), isOn: $days[day])
                    .toggleStyle(.button)
            }
        }
        .fixedSize()
    }
}

extension Weekdays {
    /// The days as the charger counts them, in the order the user is used to.
    static var week: [Int] {
        (0..<7).map { (Calendar.current.firstWeekday + 5 + $0) % 7 }
    }

    static func name(of day: Int) -> String {
        Calendar.current.shortStandaloneWeekdaySymbols[(day + 1) % 7]
    }
}

extension TimeOfDay {
    /// This time on a day without a change to or from daylight saving time.
    var date: Date {
        get {
            let parts = DateComponents(year: 2001, month: 1, day: 1,
                                       hour: Int(hour), minute: Int(minute))
            return Calendar.current.date(from: parts) ?? .distantPast
        }
        set {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            hour = UInt8(clamping: parts.hour ?? 0)
            minute = UInt8(clamping: parts.minute ?? 0)
        }
    }
}

extension Schedule {
    static func unset(hour: UInt8) -> Schedule {
        Schedule(isOn: false, hour: hour, minute: 0, days: 0)
    }

    func collides(with other: Schedule) -> Bool {
        isOn && other.isOn && time == other.time
            && (!days.isDisjoint(with: other.days) || days.isEmpty || other.days.isEmpty)
    }

    var summary: String {
        let chosen = Weekdays.week.filter { days[$0] }.map(Weekdays.name)
        let repeats = switch chosen.count {
        case 0: "once"
        case 7: "every day"
        default: chosen.formatted(.list(type: .and, width: .narrow))
        }
        return "\(time.date.formatted(date: .omitted, time: .shortened)), \(repeats)"
    }
}
