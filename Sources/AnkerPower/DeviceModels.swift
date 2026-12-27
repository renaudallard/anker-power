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

extension DeviceModel {
    /// Counted from one. A series means that the charger cannot tell more.
    private static let apple = [
        "iPhone 12 series", "iPhone 12 mini", "iPhone 12", "iPhone 12 Pro", "iPhone 12 Pro Max",
        "iPhone SE 3", "iPhone 13 series", "iPhone 13 mini", "iPhone 13", "iPhone 13 Pro",
        "iPhone 13 Pro Max", "iPhone 14 series", "iPhone 14", "iPhone 14 Pro", "iPhone 14 Plus",
        "iPhone 14 Pro Max", "iPhone 15", "iPhone 15 Plus", "iPhone 15 Pro", "iPhone 15 Pro Max",
        "iPhone 16 series", "iPhone 16", "iPhone 16 Plus", "iPhone 16e", "iPhone 16 Pro series",
        "iPhone 16 Pro", "iPhone 16 Pro Max", "iPhone 17 series", "iPhone 17", "iPhone Air",
        "iPhone 17 Pro series", "iPhone 17 Pro", "iPhone 17 Pro Max", "iPad 9 (2021)",
        "iPad 10 (2022)", "iPad 11 (2025)", "iPad Air 4 (2020)", "iPad Air 5 (2022)",
        "iPad Air 11\" (2024)", "iPad Air 13\" (2024)", "iPad Air 11\" (2025)",
        "iPad Air 13\" (2025)", "iPad mini 6 (2021)", "iPad mini 7 (2024)",
        "iPad Pro 2020 series", "iPad Pro 11\" (2020)", "iPad Pro 12.9\" (2020)",
        "iPad Pro M1 series", "iPad Pro 11\" M1 (2021)", "iPad Pro 12.9\" M1 (2021)",
        "iPad Pro M2 series", "iPad Pro 11\" M2 (2022)", "iPad Pro 12.9\" M2 (2022)",
        "iPad Pro M4 series", "iPad Pro 11\" M4 (2024)", "iPad Pro 13\" M4 (2024)",
        "iPad Pro M5 series", "iPad Pro 11\" M5 (2025)", "iPad Pro 13\" M5 (2025)",
        "MacBook Air 13\" (2020)", "MacBook Air 13\" M1 (2020)", "MacBook Pro 13.4\" (2020)",
        "MacBook Pro 13.4\" M1 (2020)", "MacBook Air 13\" M2 (2022)",
        "MacBook Air 13\" M3 (2024)", "MacBook Air 13\" M4 (2025)", "MacBook Air 15\" (2023)",
        "MacBook Air 15\" M3 (2024)", "MacBook Air 15\" M4 (2025)", "MacBook Pro 13\" M2 (2022)",
        "MacBook Pro 14\" M1 Pro (2021)", "MacBook Pro 14\" M2 Pro (2023)",
        "MacBook Pro 14\" M3 (2023)", "MacBook Pro 14\" M4 series",
        "MacBook Pro 14\" M4 Pro (2024)", "MacBook Pro 14\" M4 Max (2024)",
        "MacBook Pro 14\" M5 (2025)", "MacBook Pro 16\" M1 Max (2021)",
        "MacBook Pro 16\" M2 Pro (2023)", "MacBook Pro 16\" M3 Pro (2023)",
        "MacBook Pro 16\" M4 series", "MacBook Pro 16\" M4 Pro (2024)",
        "MacBook Pro 16\" M4 Max (2024)", "HomePod Mini", "iPhone 17e", "iPad Air 11\" (2026)",
        "iPad Air 13\" (2026)", "MacBook Air 13\" M5 (2026)", "MacBook Air 15\" M5 (2026)",
        "MacBook Pro 16\" M5 Pro (2026)", "MacBook Neo A18 Pro (2026)",
        "MacBook Pro 14\" M5 (2026)", "iPad Air 2026 series", "MacBook Pro 14\" M3 Max (2023)",
        "iPhone 18 Pro series", "iPhone 18 Pro", "iPhone 18 Pro Max", "iPhone Duo",
    ]

    private static let anker: [UInt16: String] = [
        0x1: "Power Bank 26K", 0x2: "Power Bank 20K", 0x4: "Power Bank 5K",
        0x5: "Power Bank 10K", 0x6: "Charging Base 150 W", 0x8: "Power Bank 27K",
        0x9: "Wireless Charger 35 W", 0xa: "Charger 160 W", 0xb: "Charger 250 W",
        0xc: "Charging Station 240 W", 0xd: "Power Bank 20K",
    ]

    private static let lenovo = [
        "ThinkBook 16 (2025)", "ThinkPad X1 Carbon (2025)", "YOGA Air 14c", "YOGA Pro 14s",
        "YOGA Air 15s (2025)",
    ]

    /// All that the charger can tell apart, by brand.
    static var known: [(brand: String, names: [String])] {
        [("Apple", apple), ("Anker", Set(anker.values).sorted()), ("Lenovo", lenovo)]
    }

    /// Nil if the charger only knows who made the device.
    var name: String? {
        switch brand {
        case 0x1: Self.apple.element(number)
        case 0xa: Self.anker[number].map { "Anker " + $0 }
        case 0xe: Self.lenovo.element(number)
        default: nil
        }
    }
}

extension [String] {
    fileprivate func element(_ number: UInt16) -> String? {
        (1...count).contains(Int(number)) ? self[Int(number) - 1] : nil
    }
}

struct KnownDevicesView: View {
    var body: some View {
        Form {
            ForEach(DeviceModel.known, id: \.brand) { brand in
                Section(brand.brand) {
                    ForEach(brand.names, id: \.self) { Text($0) }
                }
            }
            Section {
                Text("Of other brands the charger only knows the name.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 320, height: 420)
    }
}
