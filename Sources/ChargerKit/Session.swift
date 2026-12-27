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

import CryptoKit

/// The time as the charger wants it. It has no other source while it is only
/// used over Bluetooth.
struct ClockReading: Equatable, Sendable {
    /// Seconds since 1970.
    var time: UInt32
    /// Seconds to add to local time to get UTC, so negative east of Greenwich.
    var secondsWest: Int32
    /// The time zone in the notation of the POSIX TZ variable.
    var zone: String

    init(time: UInt32, secondsWest: Int32, zone: String) {
        self.time = time
        self.secondsWest = secondsWest
        self.zone = zone
    }
}

enum SessionError: Error, Equatable {
    /// The charger answered a request with something other than success.
    case refused(message: UInt16, status: UInt8)
    /// The charger does not want this client.
    case notAccepted
    /// An answer lacks a value or cannot be read.
    case badAnswer(message: UInt16)
    /// The charger offers no key exchange known here, or lacks a feature.
    case unsupported
    case notReady
}

/// The conversation with one charger over one connection. It turns received
/// packets into events and packets to send, and does no input or output.
struct Session {
    enum Event: Equatable, Sendable {
        /// The dial has to be pressed within this time to accept the client.
        case confirmationNeeded(seconds: Int)
        case ready
        case message(UInt16, Fields)
    }

    struct Output: Equatable, Sendable {
        var send: [UInt8]?
        var event: Event?
    }

    private enum Request {
        static let connect: UInt16 = 0x001
        static let capabilities: UInt16 = 0x003
        static let choose: UInt16 = 0x005
        static let publicKey: UInt16 = 0x021
        static let clock: UInt16 = 0x022
        static let authenticate: UInt16 = 0x027
        static let deviceInfo: UInt16 = 0x029
    }

    private enum Status {
        static let success: UInt8 = 0x00
        static let confirmationNeeded: UInt8 = 0x09
    }

    private static let clientMethods: UInt8 = 0x20
    private static let clientLimit: [UInt8] = [0x00, 0xf0]
    private static let keyExchange: UInt8 = 0x44
    /// These mark the way a command takes.
    private static let nearby: UInt8 = 0x21
    private static let overCloud: UInt8 = 0x22

    private let model: ChargerModel
    private let token: [UInt8]
    private let privateKey: P256.KeyAgreement.PrivateKey
    private let clock: @Sendable () -> ClockReading
    private let isCloud: Bool

    private var assembler = FrameAssembler()
    private var cipher = SessionCipher.opening
    /// The request whose answer comes next, or nil once the session is ready.
    private var expected: UInt16? = Request.connect
    /// The serial number of the charger, which only tells it over Bluetooth.
    private(set) var serial: String?
    private var limit: [UInt8] = []
    private var method: [UInt8] = []

    /// The charger remembers the token once accepted, so it should stay the
    /// same between connections.
    init(model: ChargerModel, token: String, clock: @escaping @Sendable () -> ClockReading) {
        self.init(model: model, token: token, privateKey: .init(), clock: clock)
    }

    init(model: ChargerModel, token: String, privateKey: P256.KeyAgreement.PrivateKey,
         clock: @escaping @Sendable () -> ClockReading) {
        self.model = model
        self.token = Array(token.utf8.prefix(Int(UInt8.max)))
        self.privateKey = privateKey
        self.clock = clock
        isCloud = false
    }

    /// For the cloud, which has dealt with keys and tokens already.
    init(cloudClock: @escaping @Sendable () -> ClockReading) {
        model = .a2345
        token = []
        privateKey = .init()
        clock = cloudClock
        isCloud = true
        expected = nil
    }

    var isReady: Bool { expected == nil }

    /// The packet that opens the conversation.
    func opening() throws -> [UInt8] {
        try request(Request.connect) { _ in }
    }

    /// The packet for a command, which only works once the session is ready.
    func packet(for command: Command) throws -> [UInt8] {
        guard isReady else { throw SessionError.notReady }
        guard model.supports(command) else { throw SessionError.unsupported }
        var writer = FieldWriter()
        writer.raw(0xa1, [isCloud ? Self.overCloud : Self.nearby])
        command.write(to: &writer, for: model)
        writer.typed(0xfe, clock().time.littleEndianBytes)
        return try packet(Frame.session, command.message, writer)
    }

    /// Takes one packet. Damaged packets are ignored, like the charger does.
    mutating func receive(_ bytes: [UInt8]) throws -> Output {
        guard let part = Frame(bytes), let frame = assembler.add(part) else { return Output() }
        if frame.channel == Frame.negotiation {
            return try negotiate(frame)
        }
        guard isReady, Frame.answers.contains(frame.channel), let fields = decode(frame) else {
            return Output()
        }
        return Output(event: .message(frame.message, fields))
    }

    /// Goes on without the answer that is due. Returns nil if it is needed.
    mutating func skip() throws -> Output? {
        guard model.leavesOutAnswers else { return nil }
        return switch expected {
        case Request.clock: try authenticate()
        case Request.authenticate: becomeReady()
        default: nil
        }
    }

    private mutating func negotiate(_ frame: Frame) throws -> Output {
        guard let expected, frame.message == expected | Frame.response else { return Output() }
        guard let fields = decode(frame), let status = fields.status else {
            throw SessionError.badAnswer(message: expected)
        }
        if expected == Request.authenticate, status == Status.confirmationNeeded {
            let window = fields.raw(0xa1).map { Int(UInt16(littleEndian: $0)) } ?? 0
            // Without any time the 160 W charger just does not want this client.
            guard window > 0 || !model.knowsAccounts else { throw SessionError.notAccepted }
            return Output(event: .confirmationNeeded(seconds: window))
        }
        guard expected != Request.authenticate || status == Status.success else {
            throw SessionError.notAccepted
        }
        guard status == Status.success
                || expected == Request.clock && model.leavesOutAnswers else {
            throw SessionError.refused(message: expected, status: status)
        }
        return try advance(from: expected, fields)
    }

    private mutating func advance(from answered: UInt16, _ fields: Fields) throws -> Output {
        switch answered {
        case Request.connect:
            return try next(Request.capabilities) {
                $0.raw(0xa3, [Self.clientMethods])
                $0.raw(0xa4, Self.clientLimit)
            }

        case Request.capabilities:
            guard let offered = fields.raw(0xa3)?.first, offered & Self.keyExchange != 0,
                  let method = fields.raw(0xa5), method.count == 1
            else { throw SessionError.unsupported }
            self.method = method
            limit = fields.raw(0xa2) ?? Self.clientLimit
            return try next(Request.deviceInfo) { _ in }

        case Request.deviceInfo:
            serial = fields.raw(0xa4).map { String(decoding: $0, as: UTF8.self) }
            return try next(Request.choose) { [limit, method] in
                $0.raw(0xa3, [Self.clientMethods])
                $0.raw(0xa4, limit)
                $0.raw(0xa5, [Self.keyExchange])
                $0.raw(0xa6, method)
            }

        case Request.choose:
            expected = Request.publicKey
            var writer = FieldWriter()
            writer.raw(0xa1, Array(privateKey.publicKey.rawRepresentation))
            return Output(send: try packet(Frame.negotiation, Request.publicKey, writer))

        case Request.publicKey:
            cipher = try exchangeKeys(fields)
            return try next(Request.clock) { [clock] in
                let reading = clock()
                $0.raw(0xa3, UInt32(bitPattern: reading.secondsWest).littleEndianBytes)
                $0.raw(0xa5, Array(reading.zone.utf8.prefix(Int(UInt8.max))))
            }

        case Request.clock:
            return try authenticate()

        default:
            return becomeReady()
        }
    }

    private mutating func authenticate() throws -> Output {
        try next(Request.authenticate) { [token] in $0.raw(0xa2, token) }
    }

    private mutating func becomeReady() -> Output {
        expected = nil
        return Output(event: .ready)
    }

    private func exchangeKeys(_ fields: Fields) throws -> SessionCipher {
        guard let raw = fields.raw(0xa1),
              let theirs = try? P256.KeyAgreement.PublicKey(rawRepresentation: raw),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: theirs),
              let cipher = SessionCipher(secret: secret.withUnsafeBytes { Array($0) })
        else { throw SessionError.badAnswer(message: Request.publicKey) }
        return cipher
    }

    private func decode(_ frame: Frame) -> Fields? {
        guard frame.encrypted else { return Fields(frame.payload) }
        return (try? cipher.open(frame.payload)).flatMap { Fields($0) }
    }

    private mutating func next(_ message: UInt16, _ fields: (inout FieldWriter) -> Void)
        throws -> Output {
        expected = message
        return Output(send: try request(message, fields))
    }

    private func request(_ message: UInt16, _ fields: (inout FieldWriter) -> Void)
        throws -> [UInt8] {
        var writer = FieldWriter()
        writer.raw(0xa1, clock().time.littleEndianBytes)
        fields(&writer)
        return try packet(Frame.negotiation, message, writer)
    }

    private func packet(_ channel: UInt8, _ message: UInt16, _ fields: FieldWriter)
        throws -> [UInt8] {
        Frame(channel: channel, message: message, encrypted: !isCloud,
              payload: isCloud ? fields.bytes : try cipher.seal(fields.bytes)).bytes
    }
}
