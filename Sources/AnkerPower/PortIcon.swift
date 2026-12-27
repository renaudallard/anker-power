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

/// The socket of a port, seen from the front.
struct PortIcon: View {
    private static let width = 30.0
    private static let line = 2.0

    let group: PortGroup

    var body: some View {
        if group.isUSBC {
            Capsule()
                .strokeBorder(lineWidth: Self.line)
                .overlay { Capsule().frame(width: 16, height: 2.5) }
                .frame(width: Self.width, height: 12)
        } else {
            RoundedRectangle(cornerRadius: 2.5)
                .strokeBorder(lineWidth: Self.line)
                .overlay(alignment: .top) {
                    Rectangle().frame(width: 20, height: 4).padding(.top, 3.5)
                }
                .frame(width: Self.width, height: 14)
        }
    }
}

struct PortLabel: View {
    @Environment(Names.self) private var names
    let group: PortGroup

    var body: some View {
        HStack(spacing: 10) {
            PortIcon(group: group)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(names.title(of: group))
        }
    }
}
