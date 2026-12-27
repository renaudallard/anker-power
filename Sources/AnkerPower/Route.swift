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
import Foundation
import Observation
import SwiftUI

/// The way to the charger: Bluetooth, or the cloud of Anker if the user wants.
@MainActor @Observable final class Route {
    private static let key = "usesCloud"

    /// Nil for Bluetooth.
    private(set) var cloud: CloudRadio?

    @ObservationIgnored let charger: Charger
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeCloud: @MainActor () -> CloudRadio
    @ObservationIgnored private let makeBluetooth: @MainActor () -> any Radio

    init(charger: Charger, cloud: CloudRadio? = nil, defaults: UserDefaults = .standard,
         makeCloud: @escaping @MainActor () -> CloudRadio = Route.makeCloud,
         makeBluetooth: @escaping @MainActor () -> any Radio = { BluetoothRadio() }) {
        self.charger = charger
        self.cloud = cloud
        self.defaults = defaults
        self.makeCloud = makeCloud
        self.makeBluetooth = makeBluetooth
    }

    /// Takes the way the user chose last.
    convenience init() {
        let cloud = UserDefaults.standard.bool(forKey: Self.key) ? Self.makeCloud() : nil
        self.init(charger: Charger(radio: cloud ?? BluetoothRadio()), cloud: cloud)
    }

    func change() {
        cloud = cloud == nil ? makeCloud() : nil
        defaults.set(cloud != nil, forKey: Self.key)
        charger.use(cloud ?? makeBluetooth())
    }

    private static func makeCloud() -> CloudRadio {
        CloudRadio(api: CloudAPI(), wire: NetworkWire(), vault: KeychainVault())
    }
}

/// Only there while the cloud is in use.
struct SignOutButton: View {
    @Environment(Charger.self) private var charger
    @Environment(Route.self) private var route

    var body: some View {
        if charger.isCloud {
            Button("Sign Out of Anker") { route.cloud?.signOut() }
        }
    }
}

/// Changes between Bluetooth and the cloud.
struct RouteButton: View {
    @Environment(Charger.self) private var charger
    @Environment(Route.self) private var route

    var body: some View {
        Button(charger.isCloud ? "Use Bluetooth" : "Use the Anker Cloud") { route.change() }
    }
}
