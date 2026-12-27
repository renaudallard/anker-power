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

/// Asks for the Anker account.
struct SignInView: View {
    @Environment(Route.self) private var route
    @State private var email = ""
    @State private var password = ""
    @State private var country = AnkerCountry.current
    @State private var problem: String?
    @State private var isBusy = false

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                Picker("Country of the account", selection: $country) {
                    ForEach(AnkerCountry.all) { Text($0.name).tag($0.id) }
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                }
            } header: {
                Text("Sign in to your Anker account")
            } footer: {
                Text("""
                    The charger has to be in this account\(isSheet ? "" : " and on Wi-Fi"), which \
                    the Anker app does. Signing in here may sign you out there. The password only \
                    goes to Anker and is not saved.
                    """)
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    if isSheet {
                        Button("Cancel", role: .cancel, action: route.cancelSignIn)
                            .keyboardShortcut(.cancelAction)
                    } else {
                        RouteButton()
                    }
                    Spacer()
                    if isBusy { ProgressView().controlSize(.small) }
                    Button("Sign In", action: signIn)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isBusy || email.isEmpty || password.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Over Bluetooth this covers the page that asked for it.
    private var isSheet: Bool { route.cloud == nil }

    private func signIn() {
        isBusy = true
        problem = nil
        Task {
            do {
                try await route.signIn(
                    email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password, country: country)
                password = ""
            } catch CloudError.refused(let reason) {
                problem = reason.isEmpty ? "Anker refused the login" : "Anker says: \(reason)"
            } catch CloudError.badAnswer {
                problem = "Anker gave an unexpected answer"
            } catch {
                problem = "Anker cannot be reached"
            }
            isBusy = false
        }
    }
}

/// A country as Anker names it. Accounts of mainland China work in another way.
struct AnkerCountry: Identifiable {
    let id: String

    static let all = """
        AL AM AR AT AU AZ BA BE BG BR BY CA CH CY CZ DE DK DZ EE EG EL ES FI FR GE HK HR HU IE IL \
        IN IS IT JO JP KR LB LI LT LU LV LY MA MD ME MK MT MX NG NL NO NZ PL PS PT RO RS RU SE SG \
        SI SK SY TN TR TW UA UK US XK ZA
        """
        .split(separator: " ").map { AnkerCountry(id: String($0)) }
        .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }

    /// The one of the Mac if Anker knows it.
    static var current: String {
        let region = Locale.current.region?.identifier
        return all.first { $0.region == region }?.id ?? "US"
    }

    var name: String { Locale.current.localizedString(forRegionCode: region) ?? id }

    /// The usual code, which differs for two countries.
    private var region: String {
        switch id {
        case "UK": "GB"
        case "EL": "GR"
        default: id
        }
    }
}
