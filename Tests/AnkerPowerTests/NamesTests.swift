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
import Observation
import Testing
@testable import AnkerPower
@testable import ChargerKit

@MainActor @Suite final class NamesTests {
    private let radio = NoRadio()
    private let defaults: UserDefaults
    private let suite = "NamesTests-\(UUID())"
    private let charger: Charger

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        charger = Charger(radio: radio, defaults: defaults, timing: Charger.Timing())
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func choose(_ id: UUID) {
        charger.forget()
        radio.listener?(.found(FoundCharger(id: id, name: "A2345_TEST")))
        charger.choose(FoundCharger(id: id, name: "A2345_TEST"))
    }

    @Test func keepsNamesOfEachCharger() {
        let names = Names(charger: charger, defaults: defaults)
        names.current = "nobody"
        names[.c1] = "nothing"
        #expect(names.current == "")
        #expect(names.title(of: .c1) == "USB-C 1")
        let (home, work) = (UUID(), UUID())
        choose(home)
        names.current = " Home "
        names[.c1] = "Lamp"
        names[.a] = "Watch"
        #expect(names.title(of: .c1) == "USB-C 1 \u{b7} Lamp")
        #expect(names.title(of: .c2) == "USB-C 2")
        choose(work)
        #expect(names.current == "")
        #expect(names.title(of: .c1) == "USB-C 1")
        names[.c1] = "  "
        #expect(names.title(of: .c1) == "USB-C 1")
        #expect(names.name(of: home) == "Home")
        #expect(names.name(of: work) == nil)

        let later = Names(charger: charger, defaults: defaults)
        choose(home)
        #expect(later.current == " Home ")
        #expect(later.title(of: .a) == "USB-A \u{b7} Watch")
        later.current = ""
        #expect(later.name(of: home) == nil)
    }

    /// A window with nothing else that changes has to show it too.
    @Test func tellsAboutOtherCharger() async {
        let names = Names(charger: charger, defaults: defaults)
        choose(UUID())
        await confirmation { changed in
            withObservationTracking {
                _ = names.title(of: .c1)
            } onChange: {
                changed()
            }
            choose(UUID())
        }
    }

    @Test func limitsLength() {
        let names = Names(charger: charger, defaults: defaults)
        choose(UUID())
        names.current = String(repeating: "x", count: 1000)
        #expect(names.current.count == 30)
        names[.c1] = String(repeating: "x", count: 1000)
        #expect(names[.c1].count == 30)
    }

    @Test func survivesDamagedSettings() {
        defaults.set(Data("nonsense".utf8), forKey: "names")
        #expect(Names(charger: charger, defaults: defaults).current == "")
    }
}
