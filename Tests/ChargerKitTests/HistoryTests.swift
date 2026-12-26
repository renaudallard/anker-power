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
import Testing
@testable import ChargerKit

@Suite struct PowerLogTests {
    private let calendar: Calendar
    private var log = PowerLog()

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Brussels"))
        self.calendar = calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12,
                      _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private mutating func add(_ watts: Double, on port: PortGroup = .c1, hours: Double = 1,
                              at date: Date) {
        log.add([port: watts], for: hours * 3600, at: date, in: calendar)
    }

    private func spans(_ period: HistoryPeriod, until now: Date) -> [PowerLog.Span] {
        log.spans(of: period, until: now, in: calendar)
    }

    @Test mutating func averagesPowerOverMeasuredTime() throws {
        let start = try date(2026, 12, 27, 12, 30)
        log.add([.c1: 60, .a: 0], for: 10, at: start + 1, in: calendar)
        log.add([.c1: 30, .c2: 9], for: 20, at: start + 599, in: calendar)
        log.add([.c1: 5], for: 1, at: start + 600, in: calendar)
        let spans = spans(.day, until: start + 700)
        #expect(spans.map(\.dates) == [start..<(start + 600), (start + 600)..<(start + 1200)])
        #expect(abs((spans[0].amount.watts[.c1] ?? 0) - 40) < 1e-9)
        #expect(abs((spans[0].amount.watts[.c2] ?? 0) - 6) < 1e-9)
        #expect(spans[0].amount.watts[.a] == nil)
        #expect(abs((spans[0].amount.energy[.c1] ?? 0) - 1200.0 / 3600) < 1e-9)
    }

    @Test mutating func keepsADayOfDetail() throws {
        let start = try date(2026, 12, 20, 0)
        for minute in stride(from: 0, to: 7 * 24 * 60, by: 5) {
            var new = PowerLog()
            new.add([.c1: 60], for: 300, at: start + Double(minute) * 60, in: calendar)
            log = log + new
        }
        let now = start + 7 * 24 * 3600 - 1
        let spans = spans(.day, until: now)
        #expect(spans.count == 144)
        #expect(spans.last.map { $0.dates.contains(now) } == true)
        let dates = PowerLog.dates(of: .day, until: now, in: calendar)
        #expect(spans.first?.dates.lowerBound == dates.lowerBound)
        #expect(spans.last?.dates.upperBound == dates.upperBound)
        #expect(self.spans(.week, until: now).count == 7)
        // Seven days of slots would take twice as much.
        #expect(try JSONEncoder().encode(log).count < 30_000)
    }

    @Test mutating func addsUpDaysAndMonths() throws {
        let now = try date(2026, 12, 27)
        for (month, day) in [(12, 27), (12, 21), (12, 20), (11, 28), (11, 27), (1, 1)] {
            try add(100, at: date(2026, month, day, 23, 59))
            try add(20, on: .a, at: date(2026, month, day, 0))
        }
        try add(100, at: date(2025, 12, 31))
        #expect(try spans(.week, until: now).map(\.dates.lowerBound)
            == [date(2026, 12, 21, 0), date(2026, 12, 27, 0)])
        #expect(try spans(.month, until: now).map(\.dates.lowerBound)
            == [date(2026, 11, 28, 0), date(2026, 12, 20, 0), date(2026, 12, 21, 0),
                date(2026, 12, 27, 0)])
        let year = spans(.year, until: now)
        #expect(try year.map(\.dates) == [
            date(2026, 1, 1, 0)..<date(2026, 2, 1, 0), date(2026, 11, 1, 0)..<date(2026, 12, 1, 0),
            date(2026, 12, 1, 0)..<date(2027, 1, 1, 0),
        ])
        #expect(year.map(\.amount.energy) == [
            [.c1: 100, .a: 20], [.c1: 200, .a: 40], [.c1: 300, .a: 60],
        ])
    }

    /// Every period covers its spans, also when the clock changes at midnight.
    @Test(arguments: ["Europe/Brussels", "America/Santiago", "Asia/Kathmandu", "Pacific/Apia",
                      "Africa/Cairo", "America/Havana", "Etc/UTC"])
    func coversEveryDay(of zone: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let start = try #require(calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)))
        var log = PowerLog()
        for hour in stride(from: 0, to: 2 * 365 * 24, by: 5) {
            log.add([.c1: 1], for: 3600, at: start + Double(hour) * 3600, in: calendar)
            guard hour > 366 * 24, hour % 4 == 0 else { continue }
            let now = start + Double(hour) * 3600
            for (period, count) in [(HistoryPeriod.week, 7), (.month, 30), (.year, 12)] {
                let dates = PowerLog.dates(of: period, until: now, in: calendar)
                let spans = log.spans(of: period, until: now, in: calendar)
                try #require(spans.count == count, "\(zone) \(period) \(now)")
                try #require(spans.first?.dates.lowerBound == dates.lowerBound)
                try #require(spans.last?.dates.upperBound == dates.upperBound)
                try #require(dates.contains(now))
                try #require(zip(spans, spans.dropFirst())
                    .allSatisfy { $0.dates.upperBound == $1.dates.lowerBound })
            }
        }
    }

    @Test mutating func staysOnTheDayInAnotherTimeZone() throws {
        try add(100, at: date(2026, 12, 26, 23))
        var tokyo = calendar
        tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let now = try date(2026, 12, 27)
        let spans = log.spans(of: .week, until: now, in: tokyo)
        #expect(spans.map { tokyo.component(.day, from: $0.dates.lowerBound) } == [26])
    }

    @Test(arguments: [2, 5000, -2])
    mutating func survivesAWrongClock(daysAhead: Int) throws {
        let now = try date(2026, 12, 27)
        let wrong = now + Double(daysAhead) * 86_400
        for slot in 0..<144 { add(60, hours: 1.0 / 6, at: now - Double(slot) * 600) }
        let before = spans(.day, until: now)
        #expect(before.count == 144)
        for slot in 144...288 {
            var log = log
            for slot in 0..<6 {
                var new = PowerLog()
                new.add([.c1: 100], for: 600, at: wrong + Double(slot) * 600, in: calendar)
                log = log + new
            }
            try #require(log.spans(of: .day, until: now, in: calendar) == before)
            add(60, hours: 1.0 / 6, at: now - Double(slot) * 600)
        }
    }
}

@MainActor @Suite final class HistoryTests {
    private let radio = FakeRadio()
    private let charger: Charger
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "HistoryTests-\(UUID())")
    private let suite = "HistoryTests-\(UUID())"
    private var file: URL { folder.appending(path: "folder/history.json") }
    private var id: UUID { radio.nearby.id }

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set("known", forKey: "token")
        defaults.set(radio.nearby.id.uuidString, forKey: "charger")
        radio.charger.acceptedTokens = ["known"]
        charger = Charger(radio: radio, defaults: defaults, timing: Charger.Timing())
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func status() async throws -> ChargerStatus {
        if charger.status == nil { radio.post(.on) }
        for _ in 0..<5000 where charger.status == nil {
            try await Task.sleep(for: .milliseconds(1))
        }
        return try #require(charger.status)
    }

    private func energy(of history: History, until now: Date) -> Double {
        history.log.spans(of: .week, until: now)
            .flatMap(\.amount.energy.values).reduce(0, +)
    }

    @Test func countsWhileConnected() async throws {
        let status = try await status()
        #expect(status.watts > 0)
        let history = History(charger: charger, file: file)
        let start = Date.now
        for second in 0...60 {
            history.record(status, of: id, at: start + Double(second))
        }
        #expect(abs(energy(of: history, until: start + 60) - status.watts / 60) < 1e-9)
        // Neither a gap, nor a clock set back, nor another charger counts.
        history.record(status, of: id, at: start + 81)
        history.record(status, of: id, at: start + 70)
        history.record(status, of: UUID(), at: start + 71)
        history.record(status, of: id, at: start + 72)
        #expect(abs(energy(of: history, until: start + 81) - status.watts / 60) < 1e-9)
        history.record(status, of: id, at: start + 92)
        #expect(abs(energy(of: history, until: start + 92) - status.watts * 80 / 3600) < 1e-9)
    }

    @Test(arguments: [true, false])
    func hearsReadings(live: Bool) async throws {
        let history = History(charger: charger, file: file)
        _ = try await status()
        for _ in 0..<5000 where history.log == PowerLog() {
            if live { try radio.push(0x303) } else { charger.perform(.readStatus) }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(energy(of: history, until: .now) > 0)
    }

    @Test func survivesQuitting() async throws {
        let status = try await status()
        let history = History(charger: charger, file: file)
        #expect(history.log == PowerLog())
        history.save()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let start = Date.now
        history.record(status, of: id, at: start)
        history.record(status, of: id, at: start + 10)
        // The first reading is saved at once, the next ones after a while.
        let first = History(charger: charger, file: file).log
        #expect(first == history.log)
        history.record(status, of: id, at: start + 20)
        #expect(History(charger: charger, file: file).log == first)
        history.save()
        #expect(History(charger: charger, file: file).log == history.log)
        #expect(history.log != first)
        for second in stride(from: 30, through: 330, by: 10) {
            history.record(status, of: id, at: start + Double(second))
        }
        #expect(energy(of: History(charger: charger, file: file), until: start + 330)
            > status.watts * 290 / 3600)
        #expect(history.canSave)
    }

    @Test func savesAfterTheClockWasSetBack() async throws {
        let status = try await status()
        let history = History(charger: charger, file: file)
        let start = Date.now
        for second in [0, 1, -3600, -3599] {
            history.record(status, of: id, at: start + Double(second))
        }
        #expect(History(charger: charger, file: file).log == history.log)
        #expect(abs(energy(of: history, until: start + 1) - status.watts * 2 / 3600) < 1e-9)
    }

    /// The charger only talks to one copy of the app at a time.
    @Test func sharesTheFileWithAnotherCopy() async throws {
        let status = try await status()
        let start = Date.now
        func record(in history: History, from second: Int) {
            for second in second...(second + 30) {
                history.record(status, of: id, at: start + Double(second))
            }
        }
        func savedSeconds() -> Double {
            energy(of: History(charger: charger, file: file), until: start + 300)
                * 3600 / status.watts
        }
        let first = History(charger: charger, file: file)
        let idle = History(charger: charger, file: file)
        record(in: first, from: 0)
        let second = History(charger: charger, file: file)
        record(in: second, from: 100)
        second.save()
        first.save()
        #expect(abs(savedSeconds() - 60) < 1e-6)
        record(in: second, from: 200)
        second.save()
        idle.save()
        first.save()
        #expect(abs(savedSeconds() - 90) < 1e-6)
        #expect(second.log == History(charger: charger, file: file).log)
    }

    @Test func keepsAFileItCannotRead() async throws {
        let status = try await status()
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: file)
        let history = History(charger: charger, file: file)
        #expect(history.log == PowerLog())
        history.record(status, of: id, at: .now)
        history.record(status, of: id, at: .now + 1)
        let files = try FileManager.default.contentsOfDirectory(
            at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        #expect(files.count == 2)
        let old = try #require(files.first { $0.lastPathComponent != "history.json" })
        #expect(try Data(contentsOf: old) == Data("damaged".utf8))
        #expect(History(charger: charger, file: file).log == history.log)
    }

    @Test func tellsWhenItCannotSave() async throws {
        let status = try await status()
        try Data().write(to: folder)
        let history = History(charger: charger, file: file)
        history.record(status, of: id, at: .now)
        #expect(history.canSave)
        history.record(status, of: id, at: .now + 1)
        #expect(!history.canSave)
        #expect(history.log != PowerLog())
        try FileManager.default.removeItem(at: folder)
        history.save()
        #expect(history.canSave)
    }
}
