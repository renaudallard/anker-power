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

import Foundation

package enum HistoryPeriod: CaseIterable, Sendable {
    case day, week, month, year
}

/// What a charger delivered over time.
package struct PowerLog: Codable, Equatable, Sendable {
    package struct Amount: Codable, Equatable, Sendable {
        /// How long it was measured.
        var seconds = 0.0
        /// In watt hours.
        package var energy: [PortGroup: Double] = [:]

        package init() {}

        /// The average while it was measured.
        package var watts: [PortGroup: Double] {
            seconds > 0 ? energy.mapValues { $0 * 3600 / seconds } : [:]
        }

        package static func + (one: Amount, other: Amount) -> Amount {
            var sum = one
            sum.seconds += other.seconds
            sum.energy.merge(other.energy, uniquingKeysWith: +)
            return sum
        }
    }

    package struct Span: Equatable, Sendable {
        package let dates: Range<Date>
        package let amount: Amount
    }

    /// A date would move to another day when the time zone changes.
    private struct Day: Codable, Hashable, Comparable {
        let year: Int
        let month: Int
        var day: Int

        init(_ date: Date, in calendar: Calendar) {
            year = calendar.component(.year, from: date)
            month = calendar.component(.month, from: date)
            day = calendar.component(.day, from: date)
        }

        static func < (one: Day, other: Day) -> Bool {
            (one.year, one.month, one.day) < (other.year, other.month, other.day)
        }

        func start(in calendar: Calendar) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
    }

    private static let slotLength: TimeInterval = 600
    private static let slotsPerDay = 144

    /// By the start of each slot.
    private var slots: [Date: Amount] = [:]
    private var days: [Day: Amount] = [:]

    package init() {}

    /// The same for everyone, as the days are stored in it.
    package static var calendar: Calendar { Calendar(identifier: .gregorian) }

    package mutating func add(_ watts: [PortGroup: Double], for seconds: TimeInterval,
                              at date: Date, in calendar: Calendar = calendar) {
        var amount = Amount()
        amount.seconds = seconds
        amount.energy = watts.filter { $0.value > 0 }.mapValues { $0 * seconds / 3600 }
        let start = Self.slot(at: date)
        slots.merge([start: amount], uniquingKeysWith: +)
        days.merge([Day(date, in: calendar): amount], uniquingKeysWith: +)
    }

    /// Forgets the oldest slots, but keeps two days of them, as some may be from
    /// a time when the clock was wrong.
    static func + (one: PowerLog, other: PowerLog) -> PowerLog {
        var sum = one
        sum.slots.merge(other.slots, uniquingKeysWith: +)
        sum.days.merge(other.days, uniquingKeysWith: +)
        for start in sum.slots.keys.sorted().dropLast(2 * slotsPerDay) {
            sum.slots[start] = nil
        }
        return sum
    }

    /// The period ends with the current slot, day or month.
    package static func dates(of period: HistoryPeriod, until now: Date,
                              in calendar: Calendar = calendar) -> Range<Date> {
        switch period {
        case .day:
            let end = slot(at: now) + slotLength
            return (end - Double(slotsPerDay) * slotLength)..<end
        case .week:
            return dates(of: 7, .day, until: now, in: calendar)
        case .month:
            return dates(of: 30, .day, until: now, in: calendar)
        case .year:
            return dates(of: 12, .month, until: now, in: calendar)
        }
    }

    /// Slots, days or months in which something was measured, in order.
    package func spans(of period: HistoryPeriod, until now: Date,
                       in calendar: Calendar = calendar) -> [Span] {
        let dates = Self.dates(of: period, until: now, in: calendar)
        guard period != .day else {
            return slots.filter { dates.contains($0.key) }.sorted { $0.key < $1.key }
                .map { Span(dates: $0.key..<($0.key + Self.slotLength), amount: $0.value) }
        }
        let unit: Calendar.Component = period == .year ? .month : .day
        let first = Day(dates.lowerBound, in: calendar)
        let end = Day(dates.upperBound, in: calendar)
        var sums: [Day: Amount] = [:]
        for (var day, amount) in days where first <= day && day < end {
            if unit == .month { day.day = 1 }
            sums.merge([day: amount], uniquingKeysWith: +)
        }
        return sums.sorted { $0.key < $1.key }.compactMap { day, amount in
            guard let start = day.start(in: calendar),
                  let end = calendar.dateInterval(of: unit, for: start)?.end else { return nil }
            return Span(dates: start..<end, amount: amount)
        }
    }

    private static func slot(at date: Date) -> Date {
        let number = (date.timeIntervalSinceReferenceDate / slotLength).rounded(.down)
        return Date(timeIntervalSinceReferenceDate: number * slotLength)
    }

    private static func dates(of count: Int, _ unit: Calendar.Component, until now: Date,
                              in calendar: Calendar) -> Range<Date> {
        guard let first = calendar.date(byAdding: unit, value: 1 - count, to: now),
              let start = calendar.dateInterval(of: unit, for: first)?.start,
              let end = calendar.dateInterval(of: unit, for: now)?.end else { return now..<now }
        return start..<end
    }
}
