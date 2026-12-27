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

/// Records what the charger delivers, as it keeps no history itself.
@MainActor package final class History {
    /// Nothing is known about the power between readings further apart.
    private static let maximumGap: TimeInterval = 20
    private static let saveInterval: TimeInterval = 300

    package private(set) var canSave = true

    private let charger: Charger
    private let file: URL
    /// What the file holds, as far as known.
    private var saved: [UUID: PowerLog] = [:]
    private var unsaved: [UUID: PowerLog] = [:]
    private var last: (charger: UUID, date: Date)?
    private var lastSave: Date?

    package init(charger: Charger, file: URL) {
        self.charger = charger
        self.file = file
        load()
        charger.listener = { [weak self] id, status in
            self?.record(status, of: id, at: .now)
        }
    }

    /// Of the charger in use, or else the one used last.
    package var log: PowerLog {
        guard let id = charger.id else { return PowerLog() }
        return (saved[id] ?? PowerLog()) + (unsaved[id] ?? PowerLog())
    }

    /// The ports of that charger.
    package var ports: [PortGroup] { charger.model.groups }

    private func load() {
        do {
            saved = try JSONDecoder().decode([UUID: PowerLog].self, from: Data(contentsOf: file))
        } catch {
            // Saving must not replace a file this version cannot read.
            let suffix = "old-\(Int(Date.now.timeIntervalSince1970))"
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension(suffix))
        }
    }

    func record(_ status: ChargerStatus, of id: UUID, at date: Date) {
        defer { last = (id, date) }
        guard let last, last.charger == id else { return }
        let seconds = date.timeIntervalSince(last.date)
        guard seconds > 0, seconds <= Self.maximumGap else { return }
        let watts = Dictionary(uniqueKeysWithValues: status.model.groups.map {
            ($0, status.watts(of: $0))
        })
        unsaved[id, default: PowerLog()].add(watts, for: seconds, at: date)
        if abs(date.timeIntervalSince(lastSave ?? .distantPast)) >= Self.saveInterval {
            lastSave = date
            save()
        }
    }

    package func save() {
        guard !unsaved.isEmpty else { return }
        // Another copy of the app may have saved something meanwhile.
        load()
        let logs = saved.merging(unsaved, uniquingKeysWith: +)
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(logs).write(to: file, options: .atomic)
            saved = logs
            unsaved = [:]
            canSave = true
        } catch {
            canSave = false
        }
    }
}
