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

/// What a message on the session channel means.
enum Report: Equatable {
    case status(ChargerStatus)
    /// The answer to a status request makes no sense.
    case badStatus
    case live(Fields)
    /// Nil if the charger has none, or one unknown here.
    case clock(ClockDisplay?)
    case accepted
    case refused
    /// Something was changed on the charger itself or by another client.
    case changed

    /// Returns nil for answers that say nothing new.
    init?(_ message: UInt16, _ fields: Fields) {
        let isAnswer = message & Frame.response != 0
        let isAccepted = fields.status == 0
        switch message & ~Frame.response {
        case Command.readStatus.message where isAnswer:
            guard isAccepted else { return nil }
            self = ChargerStatus(fields).map(Report.status) ?? .badStatus
        case Command.readLive.message where isAnswer:
            return nil
        case Command.readClock.message where isAnswer:
            self = .clock(isAccepted ? ClockDisplay(fields) : nil)
        case _ where isAnswer:
            self = isAccepted ? .accepted : .refused
        case 0x303:
            self = .live(fields)
        default:
            self = .changed
        }
    }
}
