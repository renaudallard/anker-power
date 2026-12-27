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
import Charts
import SwiftUI

struct HistoryButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Power History", systemImage: "chart.bar.xaxis") {
            openWindow(id: AnkerPowerApp.historyID)
        }
        .help("Power history")
    }
}

struct HistoryView: View {
    @State private var period = HistoryPeriod.day
    let history: History

    var body: some View {
        // Readings come every second, which is too often to draw all of it again.
        TimelineView(.periodic(from: .now, by: 10)) { context in
            HistoryContent(period: $period, log: history.log, now: context.date,
                           canSave: history.canSave)
        }
    }
}

struct HistoryContent: View {
    @Binding var period: HistoryPeriod
    /// Where the bar under the pointer starts.
    @State private var pointer: Date?
    let log: PowerLog
    let now: Date
    let canSave: Bool

    var body: some View {
        let spans = log.spans(of: period, until: now)
        let pointed = spans.first { $0.dates.lowerBound == pointer }
        let total = spans.map(\.amount).reduce(PowerLog.Amount(), +)
        Form {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(HistoryPeriod.allCases, id: \.self) { Text($0.name) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                chart(of: spans, pointed: pointed)
                    .frame(height: 220)
                    .overlay {
                        if spans.isEmpty {
                            Text("Nothing recorded in this time").foregroundStyle(.secondary)
                        }
                    }
            } footer: {
                Text("""
                    The charger keeps no history, so this only counts while the app is \
                    connected to it.
                    """)
            }
            Section {
                if let pointed {
                    rows(period.title(of: pointed.dates), period.values(of: pointed.amount),
                         unit: period.unit)
                } else {
                    rows("Total", total.energy, unit: "Wh")
                }
            }
            if !canSave {
                Label("New values cannot be saved and are lost when you quit the app.",
                      systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            }
        }
        .formStyle(.grouped)
    }

    private func chart(of spans: [PowerLog.Span], pointed: PowerLog.Span?) -> some View {
        let dates = PowerLog.dates(of: period, until: now)
        let length = dates.upperBound.timeIntervalSince(dates.lowerBound)
        let lastLabel = dates.upperBound - 0.1 * length
        let ports = PortGroup.allCases
        return Chart(spans, id: \.dates.lowerBound) { span in
            let values = period.values(of: span.amount)
            ForEach(ports.filter { values[$0] != nil }, id: \.self) { port in
                BarMark(x: .value("Time", span.dates),
                        y: .value(period.quantity, values[port] ?? 0))
                    .foregroundStyle(by: .value("Port", port.name))
                    .opacity(pointed == nil || pointed == span ? 1 : 0.4)
            }
        }
        .chartXScale(domain: dates.lowerBound...dates.upperBound)
        .chartXAxis {
            AxisMarks { mark in
                AxisGridLine()
                AxisTick()
                // There is no room for a label near the end.
                if let date = mark.as(Date.self), date < lastLabel {
                    if period == .day {
                        AxisValueLabel(format: .dateTime.hour())
                    } else {
                        AxisValueLabel()
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(format: .amount(of: period.unit)) }
        .chartForegroundStyleScale(domain: ports.map(\.name), range: ports.map(\.color))
        // The rows below tell the colors.
        .chartLegend(.hidden)
        .chartXSelection(value: Binding { pointer } set: { date in
            guard let date else {
                pointer = nil
                return
            }
            pointer = spans.first { $0.dates.contains(date) }?.dates.lowerBound
        })
    }

    @ViewBuilder
    private func rows(_ title: String, _ values: [PortGroup: Double], unit: String) -> some View {
        LabeledContent(title) {
            Text(values.values.reduce(0, +), format: .amount(of: unit)).monospacedDigit()
        }
        .font(.headline)
        ForEach(PortGroup.allCases, id: \.self) { port in
            LabeledContent {
                Text(values[port] ?? 0, format: .amount(of: unit)).monospacedDigit()
            } label: {
                HStack(spacing: 10) {
                    Circle().fill(port.color).frame(width: 10, height: 10)
                    PortLabel(group: port)
                }
            }
        }
    }
}

extension PortGroup {
    /// Any two of them also differ for people who are color blind.
    fileprivate var color: Color {
        switch self {
        case .c1: .blue
        case .c2: .orange
        case .c3: .mint
        case .c4: .pink
        case .a: .gray
        }
    }
}
