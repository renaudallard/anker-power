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

@Suite struct LimitsTests {
    private static let four: ChargingProtocols = [.pd12V, .pps11V, .pps16V, .pps21V]

    private func limits(_ limits: String, _ protocols: String? = nil) throws -> CustomLimits {
        try #require(CustomLimits(limits: hex(limits), protocols: protocols.map(hex)))
    }

    @Test func choosesProtocolsForLimits() throws {
        let stored = try limits("0100 46412d2d18", "3b00003900003b00003b0000")
        var draft = LimitsDraft(stored)
        for (group, watts) in [(PortGroup.c1, 140), (.c2, 60), (.c3, 22), (.c4, 0), (.a, 0)] {
            draft[watts: group] = watts
        }
        #expect(draft.limits.total == 222)
        #expect(draft.limits.isValid)
        #expect(draft.limits.protocolBytes == hex("3b00003900000b0000000000"))
        draft[watts: .c1] = 20
        draft[watts: .c4] = 100
        #expect(draft.limits.protocolBytes == hex("0200003900000b00003b0000"))
        for group in PortGroup.allCases {
            draft[watts: group] = 15
            draft[watts: group] = stored.watts[group] ?? 0
        }
        #expect(draft.limits == stored)
    }

    /// A slider goes through all limits on its way.
    @Test func remembersChosenProtocols() throws {
        let stored = try limits("0100 46412d2d18", "3b00003b00003b00003b0000")
        var draft = LimitsDraft(stored)
        draft[.scp, .c3] = false
        draft[.pps16V, .c3] = false
        draft[watts: .c3] = 30
        draft[.pps11V, .c3] = false
        draft[.pd12V, .c3] = true
        let expected = [100: "2a", 45: "2a", 44: "07", 21: "07", 20: "02", 15: "02", 0: "00"]
        for watts in Array(stride(from: 100, through: 0, by: -1)) + Array(0...100)
        where PortGroup.c3.allowedWatts.contains(watts) {
            draft[watts: .c3] = watts
            if let byte = expected[watts] {
                #expect(draft.limits.protocolBytes == hex("3b00003b0000\(byte)00003b0000"))
            }
        }
        draft[watts: .c3] = 45
        #expect(draft.limits != stored)
        draft[.scp, .c3] = true
        draft[.pps16V, .c3] = true
        #expect(draft.limits == stored)
    }

    @Test func rejectsBadLimits() throws {
        let limits = try limits("0100 46412d2d18")
        #expect(limits.isValid)
        for (watts, group) in [(141, PortGroup.c1), (14, .c1), (101, .c2), (-1, .c3),
                               (20, .a), (100, .c2)] {
            var draft = LimitsDraft(limits)
            draft[watts: group] = watts
            #expect(!draft.limits.isValid, "\(watts) W on \(group)")
        }
    }

    /// The bits are from the original app.
    @Test func readsProtocols() throws {
        let bits: [(ChargingProtocols, String)] = [
            (.scp, "01"), (.ufcs, "02"), (.pd12V, "04"), (.pps11V, "08"), (.pps16V, "10"),
            (.pps21V, "20"),
        ]
        #expect(bits.map(\.0) == ChargingProtocols.all)
        for (choice, byte) in bits {
            let limits = try limits("0100 46412d2d18", "0000000000003b0000 \(byte) 0000")
            #expect(limits.protocols == [.c1: [], .c2: [], .c3: .standard(at: 45), .c4: choice])
        }
    }

    /// All limits with all combinations.
    @Test func offersOnlyWhatFits() throws {
        for watts in PortGroup.c1.allowedWatts {
            for raw in UInt8(0)..<64 {
                let before = ChargingProtocols(rawValue: raw)
                let limits = try #require(CustomLimits(
                    limits: [1, 0, UInt8(watts), 0, 0, 0, 0],
                    protocols: [raw] + [UInt8](repeating: 0, count: 11)))
                for choice in ChargingProtocols.all {
                    let isKnown: Bool = switch choice {
                    case .ufcs: watts >= 15
                    case .scp, .pd12V, .pps11V: watts >= 21
                    default: watts >= 45
                    }
                    let shared = before.union(choice).intersection(Self.four)
                    let fits = isKnown && shared.rawValue.nonzeroBitCount <= 3
                    var draft = LimitsDraft(limits)
                    draft[choice, .c1] = true
                    #expect(limits.allows(choice, for: .c1) == fits)
                    #expect(draft.limits.protocols[.c1] == (fits ? before.union(choice) : before))
                    draft[choice, .c1] = false
                    #expect(!draft[choice, .c1])
                }
            }
        }
    }

    @Test func tellsWhetherItEndsByItself() throws {
        for (bytes, isOn) in [("0300 46412d2d18", false), ("0301 46412d2d18", true)] {
            var draft = LimitsDraft(try limits(bytes))
            #expect(draft.endsByItself == isOn)
            #expect(draft.limits.bytes == hex(bytes))
            draft.endsByItself.toggle()
            #expect(draft.limits.bytes == [3, isOn ? 0 : 1] + hex("46412d2d18"))
        }
    }

    /// They may be used with another charger, or after an update of its firmware.
    @Test func adaptsSavedLimits() throws {
        let with = try limits("0101 460f001e18", "2a0000020000000000040000")
        let without = try limits("0201 460f001e18")
        let other = try limits("0500 0f0f0f0f0f", "020000020000020000020000")
        #expect(with.adapted(to: with) == with)
        #expect(with.adapted(to: without) == without)
        #expect(with.adapted(to: other).bytes == hex("0501 460f001e18"))
        #expect(with.adapted(to: other).protocolBytes == with.protocolBytes)
        #expect(without.adapted(to: other).bytes == hex("0501 460f001e18"))
        #expect(without.adapted(to: other).protocolBytes == hex("3b00000200000000000b0000"))
    }

    @Test func savesLimitsByName() throws {
        let desk = try limits("0101 460f001e18", "2a0000020000000000040000")
        let travel = try limits("0000 8c6400000f")
        var saved = SavedLimits(Data())
        #expect(saved.names.isEmpty)
        for name in ["Desk 10", "desk 9", "R\u{e9}union \"1\""] { saved[name] = desk }
        saved["desk 9"] = travel
        saved = SavedLimits(saved.data)
        #expect(saved.names == ["desk 9", "Desk 10", "R\u{e9}union \"1\""])
        #expect(saved["desk 9"] == travel)
        #expect(saved["Desk 10"] == desk)
        #expect(saved["Travel"] == nil)
        saved["Desk 10"] = nil
        #expect(SavedLimits(saved.data).names == ["desk 9", "R\u{e9}union \"1\""])
    }

    @Test func skipsUnreadableSavedLimits() throws {
        let data = Data(#"{"Short": [1, 0, 70], "": [], "Good": [1, 0, 70, 0, 0, 0, 0, 59]}"#.utf8)
        var saved = SavedLimits(data)
        #expect(saved.names == ["Good"])
        #expect(try saved["Good"] == limits("0100 4600000000"))
        saved["New"] = saved["Good"]
        #expect(String(decoding: saved.data, as: UTF8.self).contains("Short"))
        for text in ["", "{", "[]", #"{"Big": [256]}"#, #"{"Text": "a"}"#] {
            #expect(SavedLimits(Data(text.utf8)).names.isEmpty)
        }
    }

    @Test func startsWithWhatFits() {
        for watts in PortGroup.c1.allowedWatts {
            let standard = ChargingProtocols.standard(at: watts)
            #expect(standard.fits && !standard.contains(.pd12V))
            #expect(standard.isSubset(of: .available(at: watts)))
        }
    }

    @Test func offersNoProtocolsWithoutSupport() throws {
        let without = try limits("0100 46412d2d18")
        var draft = LimitsDraft(without)
        draft[.scp, .c1] = true
        draft[watts: .c4] = 30
        draft[watts: .c4] = 45
        #expect(!without.allows(.scp, for: .c1))
        #expect(draft.limits == without && without.protocolBytes.isEmpty)
        let with = LimitsDraft(try limits("0100 46412d2d18", "3b00003900003b00003b0000"))
        #expect(!with.limits.allows(.ufcs, for: .a) && !with[.ufcs, .a])
        for size in [0, 3, 11, 13] {
            let bytes = [UInt8](repeating: 1, count: size)
            #expect(CustomLimits(limits: hex("0100 46412d2d18"), protocols: bytes) == without)
        }
    }
}
