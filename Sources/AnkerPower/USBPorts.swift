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
import IOKit
import IOKit.usb

extension USBDevice {
    /// All that are connected to this Mac, or nil if macOS does not tell.
    static func connected() async -> [USBDevice]? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching(kIOUSBHostDeviceClassName), &services)
            == KERN_SUCCESS else { return nil }
        // What macOS gives when there is no device at all.
        guard services != 0 else { return [] }
        defer { IOObjectRelease(services) }
        var devices: Set<USBDevice> = []
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            if let device = USBDevice(service) { devices.insert(device) }
        }
        guard IOIteratorIsValid(services) != 0 else { return nil }
        return devices.sorted { ($0.name, $0.mark) < ($1.name, $1.mark) }
    }

    /// Nil if it was just unplugged.
    private init?(_ service: io_service_t) {
        func property<Value>(_ key: String) -> Value? {
            IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?
                .takeRetainedValue() as? Value
        }
        guard let vendor: Int = property(kUSBHostMatchingPropertyVendorID),
              let product: Int = property(kUSBHostMatchingPropertyProductID) else { return nil }
        self.init(vendor: vendor, product: product, serial: property(kUSBSerialNumberString),
                  name: property(kUSBProductString))
    }
}
