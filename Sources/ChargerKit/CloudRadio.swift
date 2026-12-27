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

package enum WireEvent: Equatable, Sendable {
    case opened
    case received([UInt8])
    /// The connection got lost or could not be made.
    case closed
}

/// An encrypted connection to the message server of the cloud.
@MainActor package protocol Wire: AnyObject {
    var listener: ((WireEvent) -> Void)? { get set }

    func open(with pass: CloudPass)
    func send(_ bytes: [UInt8])
    /// No events of the old connection follow.
    func close()
}

/// Keeps a secret between runs of the program.
@MainActor package protocol Vault: AnyObject {
    func read() -> Data?
    func write(_ secret: Data?)
}

/// Reaches the charger through the cloud of Anker, for which the charger has to
/// be on Wi-Fi and in the account of the user.
@MainActor package final class CloudRadio: Radio {
    struct Timing {
        /// How long a connection may take to become ready.
        var opening: Duration = .seconds(20)
        /// The pause between looks for chargers when there was none.
        var search: Duration = .seconds(15)
        var ping: Duration = .seconds(30)
    }

    /// The server may miss one ping.
    private static let keepAlive: UInt16 = 60

    package var listener: ((RadioEvent) -> Void)? {
        didSet { listener?(access == nil ? .off(.signedOut) : .on) }
    }
    package let isCloud = true
    /// Only pictures get split, and they take another way in the cloud.
    package let maximumPacketLength = 0

    private let api: CloudAPI
    private let wire: any Wire
    private let vault: any Vault
    private let timing: Timing

    private var access: CloudAccess? {
        didSet {
            guard access != oldValue else { return }
            vault.write(access.flatMap { try? JSONEncoder().encode($0) })
        }
    }
    /// The charger to connect to, or nil without a connection.
    private var charger: CloudCharger?
    /// Whether the message server was there for this connection.
    private var isReached = false
    private var isReady = false
    /// Whether the last connection never became ready.
    private var hasFailed = false
    /// Whether the login is gone, so there is no other pass than this one.
    private var isLastTry = false
    private var reader = MQTT.Reader()
    private var work: Task<Void, Never>?
    /// Grows with every connection, as an answer may end the current one.
    private var connection = 0

    package convenience init(api: CloudAPI, wire: any Wire, vault: any Vault) {
        self.init(api: api, wire: wire, vault: vault, timing: Timing())
    }

    init(api: CloudAPI, wire: any Wire, vault: any Vault, timing: Timing) {
        self.api = api
        self.wire = wire
        self.vault = vault
        self.timing = timing
        access = vault.read().flatMap { try? JSONDecoder().decode(CloudAccess.self, from: $0) }
        wire.listener = { [weak self] in self?.handle($0) }
    }

    package func signIn(email: String, password: String, country: String) async throws {
        let token = try await api.signIn(email: email, password: password, country: country)
        // The user may have gone back to Bluetooth meanwhile.
        guard listener != nil else { return }
        disconnect()
        access = CloudAccess(token: token)
        listener?(.on)
    }

    package func signOut() {
        disconnect()
        access = nil
        listener?(.off(.signedOut))
    }

    package func search() {
        work?.cancel()
        work = Task { [weak self, timing] in
            while !Task.isCancelled, await self?.findChargers() == false {
                try? await Task.sleep(for: timing.search)
            }
        }
    }

    /// Returns false if it makes sense to try again.
    private func findChargers() async -> Bool {
        guard let token = access?.token else { return true }
        do {
            let chargers = try await api.chargers(token)
            guard !Task.isCancelled else { return true }
            access?.chargers = chargers
            for charger in chargers {
                listener?(.found(FoundCharger(id: charger.id, name: charger.name)))
            }
            return !chargers.isEmpty
        } catch {
            guard !Task.isCancelled, error as? CloudError == .signedOut else { return false }
            signOut()
            return true
        }
    }

    package func connect(to id: UUID) -> Bool {
        disconnect()
        guard let charger = access?.chargers.first(where: { $0.id == id }) else { return false }
        self.charger = charger
        connection += 1
        work = Task { [weak self, timing] in
            await self?.open()
            try? await Task.sleep(for: timing.opening)
            guard !Task.isCancelled else { return }
            self?.lose()
        }
        return true
    }

    private func open() async {
        guard let token = access?.token else { return }
        isLastTry = false
        if access?.pass == nil || hasFailed {
            do {
                let pass = try await api.pass(token)
                guard !Task.isCancelled else { return }
                access?.pass = pass
            } catch {
                guard !Task.isCancelled else { return }
                let isSignedOut = error as? CloudError == .signedOut
                guard access?.pass != nil else { return isSignedOut ? signOut() : lose() }
                isLastTry = isSignedOut
            }
        }
        guard let pass = access?.pass else { return }
        hasFailed = true
        wire.open(with: pass)
    }

    package func send(_ packet: [UInt8]) {
        guard isReady, let charger, let pass = access?.pass,
              let message = try? CloudEnvelope.wrap(packet, for: charger, pass, time: .now)
        else { return }
        wire.send(MQTT.publish(message, to: pass.requests(to: charger)))
    }

    package func disconnect() {
        work?.cancel()
        work = nil
        guard charger != nil else { return }
        charger = nil
        connection += 1
        if isReady { wire.send(MQTT.disconnect) }
        isReached = false
        isReady = false
        wire.close()
    }

    /// Without the network the pass may still work later, but not if the
    /// server refused it.
    private func lose(isRefused: Bool = false) {
        guard charger != nil else { return }
        disconnect()
        if isRefused, isLastTry { signOut() } else { listener?(.disconnected) }
    }

    private func handle(_ event: WireEvent) {
        guard charger != nil, let pass = access?.pass else { return }
        switch event {
        case .opened:
            isReached = true
            reader = MQTT.Reader()
            wire.send(MQTT.connect(clientID: pass.clientID(.random(in: 10_000...99_999)),
                                   keepAlive: Self.keepAlive))
            listener?(.reached)
        case .received(let bytes):
            guard let packets = try? reader.add(bytes) else { return lose() }
            let current = connection
            for packet in packets where current == connection { handle(packet, pass) }
        case .closed:
            // The server hangs up on a pass it does not know.
            lose(isRefused: isReached)
        }
    }

    private func handle(_ packet: MQTT.Packet, _ pass: CloudPass) {
        guard let charger else { return }
        switch packet {
        case .accepted:
            wire.send(MQTT.subscribe(to: pass.answers(of: charger) + "#"))
        case .subscribed:
            becomeReady()
        case .message(let topic, let message) where topic.hasPrefix(pass.answers(of: charger)):
            if let packet = CloudEnvelope.unwrap(message) { listener?(.received(packet)) }
        case .refused(let code):
            lose(isRefused: code != MQTT.unavailable)
        case .notSubscribed:
            lose(isRefused: true)
        case .message, .other:
            break
        }
    }

    private func becomeReady() {
        isReady = true
        hasFailed = false
        isLastTry = false
        work?.cancel()
        work = Task { [weak self, timing] in
            while !Task.isCancelled {
                try? await Task.sleep(for: timing.ping)
                guard !Task.isCancelled, let self else { return }
                wire.send(MQTT.ping)
            }
        }
        listener?(.connected)
    }
}
