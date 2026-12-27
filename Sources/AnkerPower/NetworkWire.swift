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
import Network
import Security

/// The network of the Mac.
@MainActor final class NetworkWire: Wire {
    private static let port: NWEndpoint.Port = 8883
    private static let timeout = 15
    private static let maximumLength = 0x10000

    var listener: ((WireEvent) -> Void)?

    private var connection: NWConnection?

    func open(with pass: CloudPass) {
        close()
        guard let identity = Self.identity(pass) else {
            listener?(.closed)
            return
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Self.timeout
        tcp.noDelay = true
        let connection = NWConnection(host: NWEndpoint.Host(pass.host), port: Self.port,
                                      using: NWParameters(tls: tls, tcp: tcp))
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                self.follow(state, of: connection)
            }
        }
        connection.start(queue: .main)
    }

    func send(_ bytes: [UInt8]) {
        connection?.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    func close() {
        guard let connection else { return }
        self.connection = nil
        connection.stateUpdateHandler = nil
        guard connection.state == .ready else { return connection.cancel() }
        // What was sent last still goes out.
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    private func follow(_ state: NWConnection.State, of connection: NWConnection) {
        guard connection === self.connection else { return }
        switch state {
        case .ready:
            receive(from: connection)
            listener?(.opened)
        case .waiting, .failed:
            // The charger knows better when to try again.
            lose(connection)
        default:
            break
        }
    }

    private func receive(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maximumLength) {
            [weak self, weak connection] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection else { return }
                if let data { self.listener?(.received(Array(data))) }
                guard connection === self.connection else { return }
                if isComplete || error != nil {
                    self.lose(connection)
                } else {
                    self.receive(from: connection)
                }
            }
        }
    }

    private func lose(_ lost: NWConnection) {
        lost.stateUpdateHandler = nil
        lost.cancel()
        connection = nil
        listener?(.closed)
    }

    /// Lives in memory only, so nobody finds it in the keychain.
    static func identity(_ pass: CloudPass) -> sec_identity_t? {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                          kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let certificate = content(of: pass.certificate)
                .flatMap({ SecCertificateCreateWithData(nil, $0 as CFData) }),
              let key = content(of: pass.privateKey)
                .flatMap({ SecKeyCreateWithData($0 as CFData, attributes as CFDictionary, nil) }),
              let identity = SecIdentityCreate(nil, certificate, key)
        else { return nil }
        return sec_identity_create(identity)
    }

    /// What is between the first and the last line of a PEM text.
    private static func content(of text: String) -> Data? {
        let lines = text.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-----") }
        return Data(base64Encoded: lines.joined())
    }
}

extension CloudAPI {
    init() {
        self.init(fetch: Self.fetch)
    }

    @Sendable private static func fetch(_ request: CloudRequest) async throws -> (Int, Data) {
        var web = URLRequest(url: request.url)
        web.httpMethod = "POST"
        web.allHTTPHeaderFields = request.headers
        web.httpBody = request.body
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: NoRedirects(),
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: web)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

/// Keeps a login from going to another server than the one it is meant for.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
