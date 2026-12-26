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

extension ClockReading {
    private static let zoneFile = "/etc/localtime"

    static func now() -> ClockReading {
        let west = -TimeZone.current.secondsFromGMT()
        let file = FileManager.default.contents(atPath: zoneFile) ?? Data()
        return ClockReading(time: UInt32(clamping: Int(Date.now.timeIntervalSince1970)),
                            secondsWest: Int32(clamping: west),
                            zone: rule(in: Array(file)) ?? fixedRule(secondsWest: west))
    }

    /// The rule a time zone file has as its last line, such as
    /// CET-1CEST,M3.5.0,M10.5.0/3.
    static func rule(in file: [UInt8]) -> String? {
        let newline = UInt8(ascii: "\n")
        guard file.starts(with: Array("TZif".utf8)), file.last == newline,
              let start = file.dropLast().lastIndex(of: newline)
        else { return nil }
        let rule = file[(start + 1)..<(file.count - 1)]
        guard !rule.isEmpty, rule.allSatisfy({ (0x21...0x7e).contains($0) }) else { return nil }
        return String(decoding: rule, as: UTF8.self)
    }

    /// A rule without daylight saving time, such as <+0530>-5:30.
    static func fixedRule(secondsWest: Int) -> String {
        let minutes = abs(secondsWest) / 60
        let name = String(format: "%02d%02d", minutes / 60, minutes % 60)
        let offset = String(format: "%d:%02d", minutes / 60, minutes % 60)
        return secondsWest > 0 ? "<-\(name)>\(offset)" : "<+\(name)>-\(offset)"
    }
}
