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

/// Something on a USB port of this Mac.
package struct USBDevice: Codable, Hashable, Sendable {
    let vendor: Int
    let product: Int
    /// Not every device has one. Those of the same model are all alike then.
    let serial: String?
    /// Only for the user, so it does not count when two are compared.
    package let name: String

    package init(vendor: Int, product: Int, serial: String?, name: String?) {
        self.vendor = vendor
        self.product = product
        self.serial = serial
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name.isEmpty ? "Device \(Self.number(vendor, product))" : name
    }

    /// Tells it apart from all others, also those with the same name.
    package var mark: String {
        Self.number(vendor, product) + (serial.map { " " + $0 } ?? "")
    }

    private static func number(_ vendor: Int, _ product: Int) -> String {
        String(format: "%04x:%04x", vendor, product)
    }

    package static func == (one: Self, other: Self) -> Bool {
        one.vendor == other.vendor && one.product == other.product && one.serial == other.serial
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(vendor)
        hasher.combine(product)
        hasher.combine(serial)
    }
}
