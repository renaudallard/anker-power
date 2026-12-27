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

package struct FoundCharger: Equatable, Identifiable, Sendable {
    package let id: UUID
    package let name: String
    package let model: ChargerModel

    package init(id: UUID, name: String, model: ChargerModel = .a2345) {
        self.id = id
        self.name = name
        self.model = model
    }
}

package enum RadioProblem: Equatable, Sendable {
    /// The system has not told yet, or asks the user for permission.
    case notReady
    case off, notAllowed, unsupported
    /// The cloud of Anker needs a login first.
    case signedOut
}

package enum RadioEvent: Equatable, Sendable {
    /// The radio works and can be told to search or connect.
    case on
    case off(RadioProblem)
    case found(FoundCharger)
    /// The charger is in reach and being connected.
    case reached
    /// Packets can be sent and received from now on.
    case connected
    case received([UInt8])
    /// The connection got lost or could not be made.
    case disconnected
}

/// The way to the charger, which is the Bluetooth hardware unless told
/// otherwise. It holds at most one connection.
@MainActor package protocol Radio: AnyObject {
    var listener: ((RadioEvent) -> Void)? { get set }
    /// Whether the packets go through the cloud of Anker instead, which needs
    /// no handshake.
    var isCloud: Bool { get }

    /// Reports every charger in reach until told to connect.
    func search()
    /// Connects as soon as the charger is in reach, however long that takes.
    /// Returns false if the system does not know this charger.
    func connect(to id: UUID) -> Bool
    /// The longest packet that needs no splitting.
    var maximumPacketLength: Int { get }
    func send(_ packet: [UInt8])
    /// Stops everything. No events of the old connection follow.
    func disconnect()
}
