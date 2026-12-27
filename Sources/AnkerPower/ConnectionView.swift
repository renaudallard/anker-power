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

import AppKit
import ChargerKit
import SwiftUI

/// Shown until the charger has told its status.
struct ConnectionView: View {
    private static let privacySettings =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    private static let notFound = """
        If your charger does not show up, close the Anker app on your phone, as the charger may \
        be busy with it.

        The 250 W charger also turns Bluetooth off when it is connected to Anker over Wi-Fi. \
        Block its internet access in your router, then unplug the charger for a moment.
        """
    private static let notInCloud = """
        The charger needs power and Wi-Fi, and your router has to let the charger and this Mac \
        reach the internet on port 8883. If that does not help, sign out and in again.
        """

    @Environment(Charger.self) private var charger
    @Environment(Names.self) private var names
    let state: Charger.State
    let found: [FoundCharger]
    let isUnstable: Bool

    var body: some View {
        switch state {
        case .off(.signedOut):
            SignInView()
        case .off(let problem):
            off(problem)
        case .choosing:
            choice
        case .waiting:
            progress("Looking for your charger", charger.isCloud ? Self.notInCloud : isUnstable
                ? "The connection keeps breaking. Move the Mac closer to the charger."
                    + (charger.model.knowsAccounts
                        ? " It may also only accept the Anker account it belongs to." : "")
                : Self.notFound)
        case .connecting:
            progress("Connecting", "")
        case .confirming(let end):
            confirmation(until: end)
        case .ready:
            progress("Reading the status", charger.isCloud ? Self.notInCloud : "")
        case .failed(let failure):
            failed(failure)
        }
    }

    private func off(_ problem: RadioProblem) -> some View {
        ContentUnavailableView {
            Label(problem.title, systemImage: "antenna.radiowaves.left.and.right.slash")
        } description: {
            Text(problem.advice)
        } actions: {
            if problem == .notAllowed, let settings = URL(string: Self.privacySettings) {
                Button("Open System Settings") { NSWorkspace.shared.open(settings) }
            }
            RouteButton()
        }
    }

    private var choice: some View {
        ContentUnavailableView {
            Label("Choose your charger", systemImage: "powerplug")
        } description: {
            Text(charger.isCloud
                ? "The 250 W chargers of your Anker account appear here if this Mac can reach the "
                    + "internet. Add yours in the Anker app first."
                : "Chargers in reach appear here. " + Self.notFound)
        } actions: {
            VStack(spacing: 16) {
                HStack {
                    ForEach(found) { charger in
                        Button(names.name(of: self.charger.id(of: charger.id)) ?? charger.title) {
                            self.charger.choose(charger)
                        }
                            .buttonStyle(.borderedProminent)
                    }
                    ProgressView().controlSize(.small)
                }
                wayButtons
            }
        }
    }

    private func progress(_ title: String, _ advice: String) -> some View {
        ContentUnavailableView {
            VStack(spacing: 16) {
                ProgressView()
                Text(title)
            }
        } description: {
            Text(advice)
        } actions: {
            VStack(spacing: 16) {
                AnotherChargerButton()
                wayButtons
            }
        }
    }

    private var wayButtons: some View {
        HStack {
            RouteButton()
            AccountButton()
        }
    }

    private func confirmation(until end: Date) -> some View {
        ContentUnavailableView {
            if charger.model.knowsAccounts {
                Label("Accept this Mac on the charger", systemImage: "hand.tap")
            } else {
                Label("Press the dial on the charger", systemImage: "dial.low")
            }
        } description: {
            Text(charger.model.knowsAccounts
                ? "If the charger does not ask, sign in to the Anker account it belongs to."
                : "This is only needed the first time.")
            Text(timerInterval: .distantPast...end, showsHours: false)
                .font(.title)
                .monospacedDigit()
        } actions: {
            SignInButton()
            AnotherChargerButton()
        }
    }

    private func failed(_ failure: Charger.Failure) -> some View {
        ContentUnavailableView {
            Label(failure.title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(failure.advice(for: charger.model))
        } actions: {
            Button("Try Again") { charger.start() }
                .buttonStyle(.borderedProminent)
            if failure == .notConfirmed { SignInButton() }
            AnotherChargerButton()
        }
    }
}

extension RadioProblem {
    fileprivate var title: String {
        switch self {
        case .notReady: "Waiting for Bluetooth"
        case .off: "Bluetooth is off"
        case .notAllowed: "Bluetooth is not allowed"
        case .unsupported: "Bluetooth is not available"
        case .signedOut: "Not signed in"
        }
    }

    fileprivate var advice: String {
        switch self {
        case .notReady: "Allow Anker Power to use it if macOS asks you."
        case .off: "Turn it on to connect to the charger."
        case .notAllowed: "Allow Anker Power to use Bluetooth in the privacy settings."
        case .unsupported: "Use the Anker cloud to connect to the charger."
        case .signedOut: "Sign in to your Anker account."
        }
    }
}

extension Charger.Failure {
    fileprivate var title: String {
        switch self {
        case .notConfirmed: "The charger did not accept this Mac"
        case .notUnderstood: "The charger gave an unexpected answer"
        }
    }

    fileprivate func advice(for model: ChargerModel) -> String {
        switch self {
        case .notConfirmed where model.knowsAccounts:
            "It may only accept the Anker account it belongs to. Sign in to that one."
        case .notConfirmed: "Try again and press the dial when asked."
        case .notUnderstood: "Its firmware may be too new or too old for this program."
        }
    }
}

struct AnotherChargerButton: View {
    @Environment(Charger.self) private var charger

    var body: some View {
        Button("Use Another Charger") { charger.forget() }
    }
}
